%%% Live check against Cooja (not part of rebar3 eunit).
%%%
%%% Run sim/br_cooja.csc with the Serial Socket on port 60001 and
%%% border-router.native NOT running, then in rebar3 shell:
%%%
%%%   br_radio_live:ping().
%%%
%%% Sends one link-local echo request from the border router to node 2
%%% (one hop, no RPL needed) and waits for the echo reply.
-module(br_radio_live).

-export([ping/0,
         ping/3]).

-define(WAIT_MAC_MS, 5000).
-define(WAIT_REPLY_MS, 5000).
-define(ECHO_ID, 16#e1).

ping() ->
    ping({127, 0, 0, 1}, 60001, "fe80::202:2:2:2").

ping(Host, Port, DstStr) ->
    {ok, R} = br_radio:start_link(Host, Port, self()),
    try
        ping_with(R, ip(DstStr))
    after
        br_radio:stop(R)
    end.

ping_with(R, Dst) ->
    case wait_mac(R, ?WAIT_MAC_MS) of
        undefined ->
            io:format("no MAC from the radio (is the Cooja simulation started?)~n"),
            {error, no_mac};
        {long, Mac} = BrMac ->
            io:format("radio MAC ~s~n", [hex(Mac)]),
            Src = link_local(Mac),
            Packet = echo_request(Src, Dst, 1, <<"wisun_mesh ping">>),
            Result = br_radio:send(R, Packet),
            io:format("sent ~s -> ~s, radio says ~p~n",
                      [addr(Src), addr(Dst), Result]),
            wait_reply(R, BrMac, Dst, ?WAIT_REPLY_MS)
    end.

wait_mac(_R, Left)
  when Left =< 0 ->
    undefined;
wait_mac(R, Left) ->
    case br_radio:mac(R) of
        undefined ->
            timer:sleep(100),
            wait_mac(R, Left - 100);
        Mac ->
            Mac
    end.

%% Print what comes in until the echo reply from Dst arrives
wait_reply(R, BrMac, Dst, Left) ->
    T0 = erlang:monotonic_time(millisecond),
    receive
        {br_radio, R, {rx, #{src := Dst, next_header := 58} = P, BrMacSrc}} ->
            case icmpv6:decode(maps:get(payload, P)) of
                {ok, #{kind := echo_reply, body := #{id := ?ECHO_ID} = Body}} ->
                    io:format("echo reply from ~s: seq ~p, data ~p, checksum ok: ~p~n",
                              [addr(Dst),
                               maps:get(seq, Body),
                               maps:get(data, Body),
                               icmpv6:checksum_ok(P)]),
                    {ok, Body};
                Other ->
                    io:format("rx from ~s (~p): ~p~n", [addr(Dst), BrMacSrc, Other]),
                    wait_reply(R, BrMac, Dst, Left - elapsed(T0))
            end;
        {br_radio, R, {rx, P, _MacSrc}} ->
            io:format("rx ~s -> ~s, next header ~p~n",
                      [addr(maps:get(src, P)),
                       addr(maps:get(dst, P)),
                       maps:get(next_header, P)]),
            wait_reply(R, BrMac, Dst, Left - elapsed(T0));
        {br_radio, R, {rx_error, Reason, Frame}} ->
            io:format("rx error ~p: ~s~n", [Reason, hex(Frame)]),
            wait_reply(R, BrMac, Dst, Left - elapsed(T0))
    after max(Left, 0) ->
            io:format("no echo reply within ~p ms~n", [?WAIT_REPLY_MS]),
            {error, no_reply}
    end.

%%% packets

echo_request(Src, Dst, Seq, Data) ->
    Msg0 = <<128, 0, 0:16, ?ECHO_ID:16, Seq:16, Data/binary>>,
    Csum = icmpv6:checksum(Src, Dst, Msg0),
    <<_:32, Rest/binary>> = Msg0,
    #{traffic_class => 0,
      flow_label => 0,
      hop_limit => 64,
      src => Src,
      dst => Dst,
      ext => [],
      next_header => 58,
      payload => <<128, 0, Csum:16, Rest/binary>>}.

link_local(<<B0, Rest:7/binary>>) ->
    <<16#fe80:16, 0:48, (B0 bxor 2), Rest/binary>>.

%%% printing

elapsed(T0) ->
    erlang:monotonic_time(millisecond) - T0.

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.

addr(<<A:16/binary>>) ->
    inet:ntoa(list_to_tuple([W || <<W:16>> <= A])).

hex(Bin) ->
    [io_lib:format("~2.16.0b", [B]) || <<B>> <= Bin].
