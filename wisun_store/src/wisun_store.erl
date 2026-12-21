%%% wisun_store: subscribes to wisun_mesh's MQTT topics (<prefix>/#)
%%% and keeps them in Mnesia (wisun_store_db). Talks to wisun_mesh only
%%% through the broker, so it runs on its own Erlang node.
%%% Registered as wisun_store; send/2 publishes <prefix>/tx for the web
%%% page's send form (v0.2.2).
-module(wisun_store).
-behaviour(gen_server).

-include("wisun_store.hrl").

-export([start_link/1,
         stop/1,
         send/2,
         tx_json/2,
         opts/1]).
-export([init/1,
         handle_call/3,
         handle_cast/2,
         handle_info/2,
         terminate/2]).

-define(RETRY_MS, 5000).

%% conn is the emqtt client, or undefined while the broker is away
-record(state, {opts,
                conn}).

%%====================================================================
%% API
%%====================================================================

%% Opts: a map with any of #store_opts{}'s fields, e.g. #{} for the
%% live setup or #{storage => ram_copies}
start_link(Opts) ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, opts(Opts), []).

stop(Pid) ->
    gen_server:stop(Pid).

%% Publish {"to": To, "text": Text} on <prefix>/tx; wisun_mesh sends it
%% down a source route. To is the node's address as text.
send(To, Text) ->
    gen_server:call(?MODULE, {send, To, Text}).

%% The JSON that send/2 publishes
tx_json(To, Text) ->
    iolist_to_binary(json:encode(#{to => To, text => Text})).

%% The start-up map as a #store_opts{}; an unknown key crashes, so a
%% typo shows at once
opts(Map) ->
    maps:fold(fun opt/3, #store_opts{}, Map).

opt(host, V, O) ->
    O#store_opts{host = V};
opt(port, V, O) ->
    O#store_opts{port = V};
opt(prefix, V, O) ->
    O#store_opts{prefix = V};
opt(clientid, V, O) ->
    O#store_opts{clientid = V};
opt(username, V, O) ->
    O#store_opts{username = V};
opt(password, V, O) ->
    O#store_opts{password = V};
opt(max_rx, V, O) ->
    O#store_opts{max_rx = V};
opt(storage, V, O) ->
    O#store_opts{storage = V}.

%%====================================================================
%% gen_server callbacks
%%====================================================================

init(#store_opts{storage = Storage} = Opts) ->
    process_flag(trap_exit, true),
    ok = wisun_store_db:init(Storage),
    self() ! connect,
    {ok, #state{opts = Opts}}.

handle_call({send, <<>>, _Text}, _From, S) ->
    {reply, {error, empty}, S};
handle_call({send, _To, <<>>}, _From, S) ->
    {reply, {error, empty}, S};
handle_call({send, _To, _Text}, _From, #state{conn = undefined} = S) ->
    {reply, {error, not_connected}, S};
handle_call({send, To, Text}, _From, S) ->
    {reply, publish_tx(To, Text, S), S};
handle_call(_Request, _From, S) ->
    {reply, {error, unknown_call}, S}.

handle_cast(_Request, S) ->
    {noreply, S}.

handle_info(connect, S) ->
    {noreply, connect(S)};
handle_info({'EXIT', Conn, Reason}, #state{conn = Conn} = S) when Conn =/= undefined ->
    logger:warning("wisun_store: connection exited ~p", [Reason]),
    erlang:send_after(?RETRY_MS, self(), connect),
    {noreply, S#state{conn = undefined}};
handle_info({disconnected, _Code, _Props}, S) ->
    %% emqtt exits right after this; the 'EXIT' clause reconnects
    {noreply, S};
handle_info({publish, #{topic := Topic, payload := Payload}}, #state{opts = Opts} = S) ->
    stored(Topic, wisun_store_db:handle(Topic, Payload, Opts)),
    {noreply, S};
handle_info(_Other, S) ->
    {noreply, S}.

terminate(_Reason, #state{conn = undefined}) ->
    ok;
terminate(_Reason, #state{conn = Conn}) ->
    _ = emqtt:disconnect(Conn),
    ok.

%%====================================================================
%% Internal
%%====================================================================

connect(#state{opts = Opts} = S) ->
    {ok, Conn} = emqtt:start_link(emqtt_args(Opts)),
    case emqtt:connect(Conn) of
        {ok, _Props} ->
            subscribe(Conn, Opts),
            S#state{conn = Conn};
        {error, Reason} ->
            logger:warning("wisun_store: connect failed ~p", [Reason]),
            %% its 'EXIT' (if any) is ignored: conn stays undefined
            catch emqtt:stop(Conn),
            erlang:send_after(?RETRY_MS, self(), connect),
            S
    end.

%% the retained <prefix>/node/<addr> and <prefix>/status come first,
%% then everything new
subscribe(Conn, #store_opts{prefix = Prefix}) ->
    Topic = <<Prefix/binary, "/#">>,
    {ok, _, _} = emqtt:subscribe(Conn, Topic, 1),
    logger:notice("wisun_store: connected, storing ~s", [Topic]).

emqtt_args(#store_opts{host = Host, port = Port, clientid = Id} = Opts) ->
    [{host, Host},
     {port, Port},
     {clientid, Id},
     {clean_start, true}
     | credentials(Opts)].

credentials(#store_opts{username = undefined}) ->
    [];
credentials(#store_opts{username = User, password = Pass}) ->
    [{username, User},
     {password, Pass}].

publish_tx(To, Text, #state{conn = Conn, opts = #store_opts{prefix = Prefix}}) ->
    case emqtt:publish(Conn, <<Prefix/binary, "/tx">>, tx_json(To, Text), 1) of
        {ok, _PacketId} ->
            ok;
        {error, _} = Error ->
            Error
    end.

stored(Topic, {error, Reason}) ->
    logger:warning("wisun_store: ~s not stored ~p", [Topic, Reason]);
stored(_Topic, _OkOrIgnore) ->
    ok.
