%%% The RPL root as a running process: br_radio for the radio,
%%% rpl_root for the decisions, trickle for when to send DIOs.
-module(rpl_root_server).

-behaviour(gen_server).

-export([start_link/2,
         start_link/3,
         parents/1,
         ping/2,
         ping/3,
         stop/1]).

-export([init/1,
         handle_call/3,
         handle_cast/2,
         handle_info/2,
         terminate/2]).

-define(ECHO_ID, 16#e2).
-define(PING_TIMEOUT_MS, 10000).
-define(MAC_POLL_MS, 100).

%%% API

start_link(Host, Port) ->
    start_link(Host, Port, #{}).

%% Opts: imin (ms) and doublings for the trickle timer; the defaults
%% come from the root's DIO config (2^12 ms, 8 doublings)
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

stop(Pid) ->
    gen_server:stop(Pid).

%%% gen_server

init({Host, Port, Opts}) ->
    {ok, Radio} = br_radio:start_link(Host, Port, self()),
    self() ! check_mac,
    {ok, #{radio => Radio,
           root => undefined,
           trickle => trickle:new(maps:get(imin, Opts, 4096),
                                  maps:get(doublings, Opts, 8)),
           gen => 0,
           ping_seq => 0,
           pings => #{}}}.

handle_call(parents, _From, #{root := undefined} = S) ->
    {reply, #{}, S};
handle_call(parents, _From, #{root := Root} = S) ->
    {reply, rpl_root:parents(Root), S};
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
            {noreply, start_interval(S#{root := rpl_root:new(Mac)})}
    end;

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
handle_info(_Other, S) ->
    {noreply, S}.

terminate(_Reason, #{radio := Radio}) ->
    _ = catch br_radio:stop(Radio),
    ok.

%%% internal

rx(_Packet, #{root := undefined} = S) ->
    S;
rx(Packet, #{root := Root} = S) ->
    S1 = echo_reply(Packet, S),
    {Actions, Root1} = rpl_root:handle(Packet, Root),
    lists:foldl(fun action/2, S1#{root := Root1}, Actions).

action({send, Packet}, S) ->
    send(Packet, S),
    S;
action(reset_trickle, #{trickle := T} = S) ->
    start_interval(S#{trickle := trickle:reset(T)}).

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
