%%% wisun_store: subscribes to wisun_mesh's MQTT topics (<prefix>/#)
%%% and keeps them in Mnesia (wisun_store_db). Talks to wisun_mesh only
%%% through the broker, so it runs on its own Erlang node.
%%% Registered as wisun_store; send/2 publishes <prefix>/tx for the web
%%% page's send form (v0.2.2).
-module(wisun_store).
-behaviour(gen_server).

-export([start_link/1,
         stop/1,
         send/2,
         tx_json/2]).
-export([init/1,
         handle_call/3,
         handle_cast/2,
         handle_info/2,
         terminate/2]).

-define(RETRY_MS, 5000).
-define(MAX_RX, 15000).

%% Opts: #{host => "localhost", port => 1883, prefix => <<"wisun">>,
%%         clientid => <<"wisun_store">>, username => ..., password => ...,
%%         max_rx => 15000, storage => disc_copies | ram_copies}
-spec start_link(map()) -> {ok, pid()} | {error, term()}.
start_link(Opts) ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, Opts, []).

stop(Pid) ->
    gen_server:stop(Pid).

%% Publish {"to": To, "text": Text} on <prefix>/tx: wisun_mesh sends it
%% to the node down a source route. To is the node's address as text,
%% e.g. <<"fd00::204:4:4:4">>.
-spec send(binary(), binary()) -> ok | {error, empty | not_connected | term()}.
send(To, Text) ->
    gen_server:call(?MODULE, {send, To, Text}).

%% The JSON that send/2 publishes
-spec tx_json(binary(), binary()) -> binary().
tx_json(To, Text) ->
    iolist_to_binary(json:encode(#{to => To, text => Text})).

%%====================================================================
%% gen_server callbacks
%%====================================================================

init(Opts) ->
    process_flag(trap_exit, true),
    ok = wisun_store_db:init(maps:get(storage, Opts, disc_copies)),
    self() ! connect,
    {ok, #{opts => Opts,
           db => #{prefix => maps:get(prefix, Opts, <<"wisun">>),
                   max_rx => maps:get(max_rx, Opts, ?MAX_RX)},
           conn => undefined}}.

handle_call({send, To, Text}, _From, S) when To =:= <<>>; Text =:= <<>> ->
    {reply, {error, empty}, S};
handle_call({send, _To, _Text}, _From, #{conn := undefined} = S) ->
    {reply, {error, not_connected}, S};
handle_call({send, To, Text}, _From, #{conn := Conn, db := #{prefix := Prefix}} = S) ->
    Reply = case emqtt:publish(Conn, <<Prefix/binary, "/tx">>, tx_json(To, Text), 1) of
                {ok, _PacketId} ->
                    ok;
                {error, Reason} ->
                    {error, Reason}
            end,
    {reply, Reply, S};
handle_call(_Request, _From, S) ->
    {reply, {error, unknown_call}, S}.

handle_cast(_Request, S) ->
    {noreply, S}.

handle_info(connect, S) ->
    {noreply, connect(S)};

handle_info({'EXIT', Conn, Reason}, #{conn := Conn} = S) when Conn =/= undefined ->
    logger:warning("wisun_store: connection exited ~p", [Reason]),
    erlang:send_after(?RETRY_MS, self(), connect),
    {noreply, S#{conn := undefined}};

handle_info({disconnected, _Code, _Props}, S) ->
    %% emqtt exits right after this; the 'EXIT' clause reconnects
    {noreply, S};

handle_info({publish, #{topic := Topic, payload := Payload}}, #{db := Db} = S) ->
    case wisun_store_db:handle(Topic, Payload, Db) of
        {error, Reason} ->
            logger:warning("wisun_store: ~s not stored ~p", [Topic, Reason]);
        _ ->
            ok
    end,
    {noreply, S};

handle_info(_Other, S) ->
    {noreply, S}.

terminate(_Reason, #{conn := undefined}) ->
    ok;
terminate(_Reason, #{conn := Conn}) ->
    _ = emqtt:disconnect(Conn),
    ok.

%%====================================================================
%% Internal
%%====================================================================

connect(#{opts := Opts, db := #{prefix := Prefix}} = S) ->
    Args = [{host, maps:get(host, Opts, "localhost")},
            {port, maps:get(port, Opts, 1883)},
            {clientid, maps:get(clientid, Opts, <<"wisun_store">>)},
            {clean_start, true}
            | credentials(Opts)],
    {ok, Conn} = emqtt:start_link(Args),
    case emqtt:connect(Conn) of
        {ok, _Props} ->
            %% the retained wisun/node/<addr> and wisun/status come
            %% first, then everything new
            Topic = <<Prefix/binary, "/#">>,
            {ok, _, _} = emqtt:subscribe(Conn, Topic, 1),
            logger:notice("wisun_store: connected, storing ~s", [Topic]),
            S#{conn := Conn};
        {error, Reason} ->
            logger:warning("wisun_store: connect failed ~p", [Reason]),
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
