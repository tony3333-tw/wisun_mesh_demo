%%% MQTT connector (emqtt), in the style of lora_mesh_connector_mqtt.
%%%
%%%   route events from rpl_root_server -> node_registry
%%%       -> <prefix>/node/<addr>   JSON, retained, on every change
%%%   UDP to the root on udp_port (5678, like Contiki's udp-server)
%%%       -> <prefix>/rx/<addr>     JSON
%%%   JSON published to <prefix>/tx
%%%       -> rpl_root_server:udp_send/5, down a source route
%%%   <prefix>/status (retained): {"online": true}, or {"online": false}
%%%       from the broker (last will) when wisun_mqtt goes away
%%%
%%%   {"to": "fd00::204:4:4:4", "text": "hi"}
%%%   {"to": "fd00::204:4:4:4", "data": "<base64>", "port": 8765, "src_port": 5678}
-module(wisun_mqtt).
-behaviour(gen_server).

-export([start_link/2,
         nodes/1,
         stop/1]).
-export([parse_tx/1,
         rx_json/5]).
-export([init/1,
         handle_call/3,
         handle_cast/2,
         handle_info/2,
         terminate/2]).

-define(RETRY_MS, 5000).
-define(UDP_PORT, 5678).
-define(NODE_PORT, 8765).

%%====================================================================
%% API
%%====================================================================

%% Root: a running rpl_root_server.
%% Opts: #{host => "localhost", port => 1883, prefix => <<"wisun">>,
%%         clientid => <<"wisun_mesh">>, username => ..., password => ...,
%%         udp_port => 5678}
-spec start_link(pid(), map()) -> {ok, pid()} | {error, term()}.
start_link(Root, Opts) ->
    gen_server:start_link(?MODULE, {Root, Opts}, []).

%% The registry as the maps of wisun/node/<addr>, in address order
-spec nodes(pid()) -> [map()].
nodes(Pid) ->
    gen_server:call(Pid, nodes).

stop(Pid) ->
    gen_server:stop(Pid).

%%====================================================================
%% gen_server callbacks
%%====================================================================

init({Root, Opts}) ->
    process_flag(trap_exit, true),
    UdpPort = maps:get(udp_port, Opts, ?UDP_PORT),
    ok = rpl_root_server:subscribe(Root),
    case rpl_root_server:udp_open(Root, UdpPort) of
        ok ->
            self() ! connect,
            {ok, #{root => Root,
                   opts => Opts,
                   prefix => maps:get(prefix, Opts, <<"wisun">>),
                   conn => undefined,
                   registry => undefined}};
        {error, in_use} ->
            {stop, {udp_port_in_use, UdpPort}}
    end.

handle_call(nodes, _From, #{registry := undefined} = S) ->
    {reply, [], S};
handle_call(nodes, _From, #{registry := Reg} = S) ->
    {reply, [node_registry:to_map(A, Reg) || A <- node_registry:addrs(all, Reg)], S};
handle_call(_Request, _From, S) ->
    {reply, {error, unknown_call}, S}.

handle_cast(_Request, S) ->
    {noreply, S}.

handle_info(connect, S) ->
    {noreply, connect(S)};

handle_info({'EXIT', Conn, Reason}, #{conn := Conn} = S) when Conn =/= undefined ->
    logger:warning("wisun_mqtt: connection exited ~p", [Reason]),
    erlang:send_after(?RETRY_MS, self(), connect),
    {noreply, S#{conn := undefined}};

handle_info({disconnected, _Code, _Props}, S) ->
    %% emqtt exits right after this; the 'EXIT' clause reconnects
    {noreply, S};

%% route events -> registry -> wisun/node/<addr>
handle_info({rpl_root, Root, {route, Target, Parent}}, #{root := Root} = S) ->
    Reg = registry(S),
    Moved = case node_registry:get(Target, Reg) of
                {ok, #{parent := Parent, reachable := true}} ->
                    false;
                _ ->
                    true
            end,
    Reg1 = node_registry:route(Target, Parent, now_s(), Reg),
    S1 = S#{registry := Reg1},
    %% a new node, a new parent or a node back again can change the
    %% hops of the nodes below it: publish them all; a refresh only
    %% moves last_heard
    case Moved of
        true ->
            publish_nodes(S1);
        false ->
            publish_node(Target, S1)
    end,
    {noreply, S1};
handle_info({rpl_root, Root, {gone, Target}}, #{root := Root} = S) ->
    S1 = S#{registry := node_registry:gone(Target, now_s(), registry(S))},
    publish_nodes(S1),
    {noreply, S1};

%% UDP to the root -> wisun/rx/<addr>
handle_info({udp, Src, _SrcPort, _DstPort, _Data}, #{conn := undefined} = S) ->
    logger:warning("wisun_mqtt: rx from ~s dropped, broker not connected",
                   [node_registry:addr_text(Src)]),
    {noreply, S};
handle_info({udp, Src, SrcPort, DstPort, Data}, #{conn := Conn, prefix := Prefix} = S) ->
    Hops = case S of
               #{registry := undefined} ->
                   undefined;
               #{registry := Reg} ->
                   node_registry:hops(Src, Reg)
           end,
    Topic = <<Prefix/binary, "/rx/", (node_registry:addr_text(Src))/binary>>,
    ok = emqtt:publish(Conn, Topic, rx_json(Src, SrcPort, DstPort, Data, Hops), 0),
    {noreply, S};

%% wisun/tx -> UDP down a source route
handle_info({publish, #{payload := Payload}}, #{root := Root} = S) ->
    case parse_tx(Payload) of
        {ok, {To, SrcPort, DstPort, Data}} ->
            case rpl_root_server:udp_send(Root, To, SrcPort, DstPort, Data) of
                ok ->
                    ok;
                {error, Reason} ->
                    logger:warning("wisun_mqtt: send to ~s failed ~p",
                                   [node_registry:addr_text(To), Reason])
            end;
        {error, Reason} ->
            logger:warning("wisun_mqtt: bad tx ~p", [Reason])
    end,
    {noreply, S};

handle_info(_Other, S) ->
    {noreply, S}.

terminate(_Reason, #{conn := undefined}) ->
    ok;
terminate(_Reason, #{conn := Conn, prefix := Prefix}) ->
    %% a clean goodbye: the broker does not send the last will
    _ = emqtt:publish(Conn, <<Prefix/binary, "/status">>, json(#{online => false}),
                      [{qos, 1}, {retain, true}]),
    _ = emqtt:disconnect(Conn),
    ok.

%%====================================================================
%% Pure helpers (tested in wisun_mqtt_tests)
%%====================================================================

%% wisun/tx JSON -> {ok, {To, SrcPort, DstPort, Data}} | {error, Reason}
-spec parse_tx(binary()) ->
          {ok, {<<_:128>>, 0..16#ffff, 0..16#ffff, binary()}} | {error, term()}.
parse_tx(Payload) ->
    try json:decode(Payload) of
        Cmd when is_map(Cmd) ->
            tx(Cmd);
        _ ->
            {error, not_an_object}
    catch
        error:_ ->
            {error, bad_json}
    end.

tx(#{<<"to">> := To} = Cmd) ->
    case {addr(To), data(Cmd), port(<<"src_port">>, ?UDP_PORT, Cmd), port(<<"port">>, ?NODE_PORT, Cmd)} of
        {error, _, _, _} ->
            {error, {bad_to, To}};
        {_, error, _, _} ->
            {error, no_text};
        {_, _, error, _} ->
            {error, bad_src_port};
        {_, _, _, error} ->
            {error, bad_port};
        {Addr, Data, SrcPort, DstPort} ->
            {ok, {Addr, SrcPort, DstPort, Data}}
    end;
tx(_) ->
    {error, no_to}.

addr(Text) when is_binary(Text) ->
    case inet:parse_ipv6strict_address(binary_to_list(Text)) of
        {ok, T} ->
            << <<W:16>> || W <- tuple_to_list(T) >>;
        {error, _} ->
            error
    end;
addr(_) ->
    error.

data(#{<<"text">> := Text}) when is_binary(Text) ->
    Text;
data(#{<<"data">> := B64}) when is_binary(B64) ->
    try
        base64:decode(B64)
    catch
        error:_ ->
            error
    end;
data(_) ->
    error.

port(Key, Default, Cmd) ->
    case maps:get(Key, Cmd, Default) of
        P when is_integer(P), P >= 0, P =< 16#ffff ->
            P;
        _ ->
            error
    end.

%% wisun/rx JSON: "text" for printable UTF-8, otherwise "data" in base64;
%% hops null when unknown
-spec rx_json(<<_:128>>, 0..16#ffff, 0..16#ffff, binary(),
              pos_integer() | undefined) -> binary().
rx_json(Src, SrcPort, DstPort, Data, Hops) ->
    Body = case is_text(Data) of
               true ->
                   #{text => Data};
               false ->
                   #{data => base64:encode(Data)}
           end,
    json(Body#{from => node_registry:addr_text(Src),
               src_port => SrcPort,
               dst_port => DstPort,
               hops => case Hops of
                           undefined ->
                               null;
                           H ->
                               H
                       end}).

is_text(Data) ->
    case unicode:characters_to_list(Data) of
        Chars when is_list(Chars) ->
            lists:all(fun(C) -> C >= 32 orelse C =:= $\t orelse C =:= $\n orelse C =:= $\r end,
                      Chars);
        _ ->
            false
    end.

%%====================================================================
%% Internal
%%====================================================================

connect(#{opts := Opts, prefix := Prefix} = S) ->
    Args = [{host, maps:get(host, Opts, "localhost")},
            {port, maps:get(port, Opts, 1883)},
            {clientid, maps:get(clientid, Opts, <<"wisun_mesh">>)},
            {clean_start, true},
            {will_topic, <<Prefix/binary, "/status">>},
            {will_payload, json(#{online => false})},
            {will_retain, true},
            {will_qos, 1}
            | credentials(Opts)],
    {ok, Conn} = emqtt:start_link(Args),
    case emqtt:connect(Conn) of
        {ok, _Props} ->
            TxTopic = <<Prefix/binary, "/tx">>,
            {ok, _, _} = emqtt:subscribe(Conn, TxTopic, 1),
            {ok, _} = emqtt:publish(Conn, <<Prefix/binary, "/status">>, json(#{online => true}),
                                    [{qos, 1}, {retain, true}]),
            logger:notice("wisun_mqtt: connected, listening on ~s", [TxTopic]),
            S1 = S#{conn := Conn},
            publish_nodes(S1),
            S1;
        {error, Reason} ->
            logger:warning("wisun_mqtt: connect failed ~p", [Reason]),
            %% its 'EXIT' (if any) is ignored: conn stays undefined
            catch emqtt:stop(Conn),
            erlang:send_after(?RETRY_MS, self(), connect),
            S
    end.

credentials(#{username := User, password := Pass}) ->
    [{username, User},
     {password, Pass}];
credentials(_) ->
    [].

%% the registry is made at the first route event, when the root's
%% address is known
registry(#{registry := undefined, root := Root}) ->
    {ok, Id} = rpl_root_server:dodag_id(Root),
    node_registry:new(Id);
registry(#{registry := Reg}) ->
    Reg.

publish_nodes(#{conn := undefined}) ->
    ok;
publish_nodes(#{registry := undefined}) ->
    ok;
publish_nodes(#{registry := Reg} = S) ->
    lists:foreach(fun(A) -> publish_node(A, S) end, node_registry:addrs(all, Reg)).

publish_node(_Addr, #{conn := undefined}) ->
    ok;
publish_node(Addr, #{conn := Conn, prefix := Prefix, registry := Reg}) ->
    Topic = <<Prefix/binary, "/node/", (node_registry:addr_text(Addr))/binary>>,
    ok = emqtt:publish(Conn, Topic, node_registry:to_json(Addr, Reg), [{qos, 0}, {retain, true}]).

json(Term) ->
    iolist_to_binary(json:encode(Term)).

now_s() ->
    erlang:system_time(second).
