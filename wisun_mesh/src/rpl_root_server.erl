%%% The RPL root as a running process: br_radio for the radio,
%%% rpl_root for the decisions, trickle for when to send DIOs,
%%% br_udp for which Erlang process owns which UDP port.
-module(rpl_root_server).

-behaviour(gen_server).

-export([start_link/2,
         start_link/3,
         parents/1,
         ping/2,
         ping/3,
         udp_open/2,
         udp_close/2,
         udp_send/5,
         subscribe/1,
         dodag_id/1,
         stop/1]).

-export([init/1,
         handle_call/3,
         handle_cast/2,
         handle_info/2,
         terminate/2]).

-define(ECHO_ID, 16#e2).
-define(PING_TIMEOUT_MS, 10000).
-define(MAC_POLL_MS, 100).
-define(EXPIRE_CHECK_MS, 10000).
-define(STARTUP_MS, 10000).

%%% API

start_link(Host, Port) ->
    start_link(Host, Port, #{}).

%% Opts: imin (ms) and doublings for the trickle timer; the defaults
%% come from the root's DIO config (2^12 ms, 8 doublings).
%% default_lifetime and lifetime_unit (s) go into the DIO config and set
%% how long a route lasts (default 30 * 60 s, see rpl_root:new/2);
%% expire_check_ms is how often expired routes are removed (10 s).
%% startup_ms is how long the root listens after its multicast DIS
%% before its first DIO (10 s; see rpl_root:start/1).
start_link(Host, Port, Opts) ->
    gen_server:start_link(?MODULE, {Host, Port, Opts}, []).

%% Target => parent, as learnt from DAOs
-spec parents(pid()) -> #{binary() => binary()}.
parents(Pid) ->
    gen_server:call(Pid, parents).

%% Echo request to Dst (a global address in the DODAG), down a source
%% route; waits for the echo reply
-spec ping(pid(), <<_:128>>) ->
          {ok, map()} | {error, no_root | no_route | timeout}.
ping(Pid, Dst) ->
    ping(Pid, Dst, ?PING_TIMEOUT_MS).

ping(Pid, Dst, TimeoutMs) ->
    gen_server:call(Pid, {ping, Dst, TimeoutMs}, TimeoutMs + 1000).

%% The calling process owns UDP Port at the root: each datagram to
%% the root's address on that port comes as
%% {udp, Src, SrcPort, DstPort, Data}. The port closes when the
%% owner dies.
-spec udp_open(pid(), 0..16#ffff) -> ok | {error, in_use}.
udp_open(Pid, Port) ->
    gen_server:call(Pid, {udp_open, Port, self()}).

-spec udp_close(pid(), 0..16#ffff) -> ok.
udp_close(Pid, Port) ->
    gen_server:call(Pid, {udp_close, Port}).

%% A UDP datagram from the root's address to Dst, down a source route
-spec udp_send(pid(), <<_:128>>, 0..16#ffff, 0..16#ffff, binary()) ->
          ok | {error, no_root | no_route}.
udp_send(Pid, Dst, SrcPort, DstPort, Data) ->
    gen_server:call(Pid, {udp_send, Dst, SrcPort, DstPort, Data}).

%% The calling process gets route events until it dies (v0.2.0a):
%%   {rpl_root, Pid, {route, Target, Parent}}  on a new route, a new
%%                                             parent or a refresh (DAO)
%%   {rpl_root, Pid, {gone, Target}}           on expiry or a No-Path DAO
%% The root's global address, once the radio's MAC is known (v0.2.0b)
-spec dodag_id(pid()) -> {ok, <<_:128>>} | {error, no_root}.
dodag_id(Pid) ->
    gen_server:call(Pid, dodag_id).

-spec subscribe(pid()) -> ok.
subscribe(Pid) ->
    gen_server:call(Pid, {subscribe, self()}).

stop(Pid) ->
    gen_server:stop(Pid).

%%% gen_server

init({Host, Port, Opts}) ->
    {ok, Radio} = br_radio:start_link(Host, Port, self()),
    self() ! check_mac,
    ExpireMs = maps:get(expire_check_ms, Opts, ?EXPIRE_CHECK_MS),
    erlang:send_after(ExpireMs, self(), expire_routes),
    {ok, #{radio => Radio,
           root_opts => maps:with([default_lifetime, lifetime_unit], Opts),
           expire_ms => ExpireMs,
           startup_ms => maps:get(startup_ms, Opts, ?STARTUP_MS),
           root => undefined,
           trickle => trickle:new(maps:get(imin, Opts, 4096),
                                  maps:get(doublings, Opts, 8)),
           gen => 0,
           ping_seq => 0,
           pings => #{},
           udp => br_udp:new(),
           subscribers => []}}.

handle_call(parents, _From, #{root := undefined} = S) ->
    {reply, #{}, S};
handle_call(parents, _From, #{root := Root} = S) ->
    {reply, rpl_root:parents(Root), S};
handle_call({udp_open, Port, Owner}, _From, #{udp := Reg} = S) ->
    case br_udp:open(Port, Owner, Reg) of
        {ok, Reg1} ->
            %% one monitor per owner, set at its first port
            _ = case br_udp:ports(Owner, Reg) of
                    [] ->
                        erlang:monitor(process, Owner);
                    _ ->
                        ok
                end,
            {reply, ok, S#{udp := Reg1}};
        {error, in_use} = Error ->
            {reply, Error, S}
    end;
handle_call(dodag_id, _From, #{root := undefined} = S) ->
    {reply, {error, no_root}, S};
handle_call(dodag_id, _From, #{root := Root} = S) ->
    {reply, {ok, rpl_root:dodag_id(Root)}, S};
handle_call({subscribe, Sub}, _From, #{subscribers := Subs} = S) ->
    case lists:member(Sub, Subs) of
        true ->
            {reply, ok, S};
        false ->
            _ = erlang:monitor(process, Sub),
            {reply, ok, S#{subscribers := [Sub | Subs]}}
    end;
handle_call({udp_close, Port}, _From, #{udp := Reg} = S) ->
    {reply, ok, S#{udp := br_udp:close(Port, Reg)}};
handle_call({udp_send, _Dst, _SrcPort, _DstPort, _Data}, _From,
            #{root := undefined} = S) ->
    {reply, {error, no_root}, S};
handle_call({udp_send, Dst, SrcPort, DstPort, Data}, _From, #{root := Root} = S) ->
    case rpl_root:route(Dst, Root) of
        {ok, Path} ->
            send(udp_packet(Path, SrcPort, DstPort, Data, Root), S),
            {reply, ok, S};
        error ->
            {reply, {error, no_route}, S}
    end;
handle_call({ping, _Dst, _TimeoutMs}, _From, #{root := undefined} = S) ->
    {reply, {error, no_root}, S};
handle_call({ping, Dst, TimeoutMs}, From, S) ->
    #{root := Root, ping_seq := Seq, pings := Pings} = S,
    case rpl_root:route(Dst, Root) of
        {ok, Path} ->
            send(echo_request(Path, Seq, Root), S),
            TRef = erlang:send_after(TimeoutMs, self(), {ping_timeout, Seq}),
            {noreply, S#{ping_seq := (Seq + 1) band 16#ffff,
                         pings := Pings#{Seq => {From, TRef}}}};
        error ->
            {reply, {error, no_route}, S}
    end.

handle_cast(_Msg, S) ->
    {noreply, S}.

%% wait for the radio's MAC, then become the root
handle_info(check_mac, #{radio := Radio} = S) ->
    case br_radio:mac(Radio) of
        undefined ->
            erlang:send_after(?MAC_POLL_MS, self(), check_mac),
            {noreply, S};
        Mac ->
            %% ask the nodes first; DIOs start after the listen window
            #{root_opts := RootOpts, startup_ms := StartupMs} = S,
            Root = rpl_root:listen(rpl_root:new(Mac, RootOpts)),
            send(rpl_root:dis_packet(Root), S),
            erlang:send_after(StartupMs, self(), startup_done),
            {noreply, S#{root := Root}}
    end;

%% end of the listen window: maybe a new version, then the DIOs start
handle_info(startup_done, #{root := Root} = S) ->
    {noreply, start_interval(S#{root := rpl_root:start(Root)})};

%% trickle: send the DIO, or start the next interval
handle_info({trickle_fire, Gen}, #{gen := Gen, root := Root} = S) ->
    send(rpl_root:dio_packet(Root), S),
    {noreply, S};
handle_info({trickle_end, Gen}, #{gen := Gen, trickle := T} = S) ->
    {noreply, start_interval(S#{trickle := trickle:next(T)})};
handle_info({trickle_fire, _OldGen}, S) ->
    {noreply, S};
handle_info({trickle_end, _OldGen}, S) ->
    {noreply, S};

%% received packets
handle_info({br_radio, Radio, {rx, Packet, _MacSrc}}, #{radio := Radio} = S) ->
    {noreply, rx(Packet, S)};
handle_info({br_radio, Radio, {rx_error, _Reason, _Frame}}, #{radio := Radio} = S) ->
    {noreply, S};

handle_info({ping_timeout, Seq}, #{pings := Pings} = S) ->
    case maps:take(Seq, Pings) of
        {{From, _TRef}, Pings1} ->
            gen_server:reply(From, {error, timeout}),
            {noreply, S#{pings := Pings1}};
        error ->
            {noreply, S}
    end;

%% routes whose DAO lifetime has run out are forgotten
handle_info(expire_routes, #{expire_ms := ExpireMs} = S) ->
    erlang:send_after(ExpireMs, self(), expire_routes),
    case S of
        #{root := undefined} ->
            {noreply, S};
        #{root := Root} ->
            {_Gone, Root1} = rpl_root:expire(now_ms(), Root),
            {noreply, notify(Root, S#{root := Root1})}
    end;

%% a UDP port owner has died: its ports close
%% (or a subscriber has died: it gets no more events)
handle_info({'DOWN', _Ref, process, Pid, _Reason},
            #{udp := Reg, subscribers := Subs} = S) ->
    {noreply, S#{udp := br_udp:down(Pid, Reg),
                 subscribers := lists:delete(Pid, Subs)}};
handle_info(_Other, S) ->
    {noreply, S}.

terminate(_Reason, #{radio := Radio}) ->
    _ = catch br_radio:stop(Radio),
    ok.

%%% internal

rx(_Packet, #{root := undefined} = S) ->
    S;
rx(Packet, #{root := Root} = S) ->
    ok = udp_in(Packet, S),
    S1 = echo_reply(Packet, S),
    {Actions, Root1} = rpl_root:handle(Packet, now_ms(), Root),
    S2 = lists:foldl(fun action/2, S1#{root := Root1}, Actions),
    notify(Root, S2).

%% Tell the subscribers what changed in the routes between the root
%% state Before and the current one
notify(_Before, #{subscribers := []} = S) ->
    S;
notify(Before, #{root := After, subscribers := Subs} = S) ->
    Events = route_events(rpl_root:routes(Before), rpl_root:routes(After)),
    [Sub ! {rpl_root, self(), Event} || Sub <- Subs, Event <- Events],
    S.

route_events(Old, New) ->
    Changed = [{route, T, P} || {T, {P, _At} = Route} <- lists:sort(maps:to_list(New)),
                                maps:get(T, Old, none) =/= Route],
    Gone = [{gone, T} || T <- lists:sort(maps:keys(Old)),
                         not maps:is_key(T, New)],
    Changed ++ Gone.

action({send, Packet}, S) ->
    send(Packet, S),
    S;
action(reset_trickle, #{trickle := T} = S) ->
    start_interval(S#{trickle := trickle:reset(T)}).

now_ms() ->
    erlang:monotonic_time(millisecond).

%% a new trickle interval; timers of the old one are ignored (gen)
start_interval(#{trickle := T, gen := Gen0} = S) ->
    Gen = Gen0 + 1,
    erlang:send_after(trickle:fire_at(T, rand:uniform()), self(), {trickle_fire, Gen}),
    erlang:send_after(trickle:interval(T), self(), {trickle_end, Gen}),
    S#{gen := Gen}.

%% br_radio:send/2 waits for the radio's "!R": do not block the root
send(Packet, #{radio := Radio}) ->
    _ = spawn(fun() -> br_radio:send(Radio, Packet) end),
    ok.

%%% UDP

udp_in(Packet, #{root := Root, udp := Reg}) ->
    case br_udp:rx(Packet, rpl_root:dodag_id(Root), Reg) of
        {deliver, Owner, Msg} ->
            Owner ! Msg,
            ok;
        drop ->
            ok
    end.

udp_packet(Path, SrcPort, DstPort, Data, Root) ->
    Src = rpl_root:dodag_id(Root),
    Final = lists:last(Path),
    {FirstHop, Srh} = rpl_srh:encode(Path),
    #{traffic_class => 0,
      flow_label => 0,
      hop_limit => 64,
      src => Src,
      dst => FirstHop,
      ext => [{routing, Srh}],
      next_header => 17,
      payload => udp:encode(Src, Final, SrcPort, DstPort, Data)}.

%%% ping

echo_request(Path, Seq, Root) ->
    Src = rpl_root:dodag_id(Root),
    Final = lists:last(Path),
    {FirstHop, Srh} = rpl_srh:encode(Path),
    Msg = #{type => 128,
            code => 0,
            checksum => 0,
            kind => echo_request,
            body => #{id => ?ECHO_ID,
                      seq => Seq,
                      data => <<"wisun_mesh root ping">>}},
    #{traffic_class => 0,
      flow_label => 0,
      hop_limit => 64,
      src => Src,
      dst => FirstHop,
      ext => [{routing, Srh}],
      next_header => 58,
      payload => icmpv6:encode(Src, Final, Msg)}.

echo_reply(#{next_header := 58, src := Src, payload := Payload} = Packet, #{pings := Pings} = S) ->
    case icmpv6:decode(Payload) of
        {ok, #{kind := echo_reply, body := #{id := ?ECHO_ID, seq := Seq} = Body}} ->
            case maps:take(Seq, Pings) of
                {{From, TRef}, Pings1} ->
                    _ = erlang:cancel_timer(TRef),
                    gen_server:reply(From,
                                     {ok, Body#{from => Src,
                                                checksum_ok => icmpv6:checksum_ok(Packet)}}),
                    S#{pings := Pings1};
                error ->
                    S
            end;
        _ ->
            S
    end;
echo_reply(_Packet, S) ->
    S.
