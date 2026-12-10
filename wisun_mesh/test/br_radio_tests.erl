%%% br_radio against a fake radio (plain TCP listener); no Cooja needed.
-module(br_radio_tests).

-include_lib("eunit/include/eunit.hrl").

-define(MAC, <<0, 1, 0, 1, 0, 1, 0, 1>>).
-define(NODE2, <<0, 2, 0, 2, 0, 2, 0, 2>>).

fake_radio_test() ->
    {Listen, R, Radio} = connect(),

    %% 1. no MAC yet: nothing is sent
    ?assertEqual({error, no_mac}, br_radio:send(R, echo(1))),

    %% 2. the "?M" handshake gives the MAC
    ok = gen_tcp:send(Radio, slip_codec:encode(<<"!M", ?MAC/binary>>)),
    ?assertEqual({long, ?MAC}, wait_mac(R, 20)),

    %% 3. send: the "!S" from br_tx goes out, the "!R" with the same
    %%    session id is the answer
    Self = self(),
    _ = spawn_link(fun() -> Self ! {result, br_radio:send(R, echo(1))} end),
    {ok, Sent} = gen_tcp:recv(Radio, 0, 2000),
    Expected = br_tx:command(echo(1), {long, ?MAC}, 0, 0),
    ?assertEqual(slip_codec:encode(slip_cmd:encode(Expected)), Sent),
    ok = gen_tcp:send(Radio, slip_codec:encode(<<"!R", 0, 0, 1>>)),
    ?assertEqual({ok, 0, 1}, result()),

    %% 4. no "!R": timeout; session id and sequence number move on
    ?assertEqual({error, timeout}, br_radio:send(R, echo(2), 200)),
    {ok, Sent2} = gen_tcp:recv(Radio, 0, 2000),
    Expected2 = br_tx:command(echo(2), {long, ?MAC}, 1, 1),
    ?assertEqual(slip_codec:encode(slip_cmd:encode(Expected2)), Sent2),

    %% 5. a received frame comes to the owner decoded
    Reply = reply(),
    Frame = br_tx:frame(Reply, {long, ?NODE2}, 9),
    ok = gen_tcp:send(Radio, slip_codec:encode(Frame)),
    receive
        {br_radio, R, Msg} ->
            ?assertEqual({rx, Reply, {long, ?NODE2}}, Msg)
    after 2000 ->
            ?assert(false)
    end,

    %% 6. a frame that does not decode is reported, not dropped
    ok = gen_tcp:send(Radio, slip_codec:encode(<<16#41, 16#d8>>)),
    receive
        {br_radio, R, {rx_error, _Reason, <<16#41, 16#d8>>}} ->
            ok
    after 2000 ->
            ?assert(false)
    end,

    ok = br_radio:stop(R),
    ok = gen_tcp:close(Radio),
    ok = gen_tcp:close(Listen).

%%% helpers

connect() ->
    {ok, Listen} = gen_tcp:listen(0, [binary,
                                      {active, false},
                                      {reuseaddr, true}]),
    {ok, Port} = inet:port(Listen),
    {ok, R} = br_radio:start_link({127, 0, 0, 1}, Port, self()),
    {ok, Radio} = gen_tcp:accept(Listen, 2000),
    {ok, Asked} = gen_tcp:recv(Radio, 0, 2000),
    ?assertEqual(slip_codec:encode(<<"?M">>), Asked),
    {Listen, R, Radio}.

wait_mac(_R, 0) ->
    undefined;
wait_mac(R, N) ->
    case br_radio:mac(R) of
        undefined ->
            timer:sleep(50),
            wait_mac(R, N - 1);
        Mac ->
            Mac
    end.

result() ->
    receive
        {result, Res} ->
            Res
    after 3000 ->
            no_result
    end.

%% link-local echo request, border router -> node 2
echo(Seq) ->
    packet(ip("fe80::201:1:1:1"),
           ip("fe80::202:2:2:2"),
           <<128, 0, 0, 0, 0, 16#e1, Seq:16>>).

%% link-local echo reply, node 2 -> border router
reply() ->
    packet(ip("fe80::202:2:2:2"),
           ip("fe80::201:1:1:1"),
           <<129, 0, 0, 0, 0, 16#e1, 1:16>>).

packet(Src, Dst, Payload) ->
    #{traffic_class => 0,
      flow_label => 0,
      hop_limit => 64,
      src => Src,
      dst => Dst,
      ext => [],
      next_header => 58,
      payload => Payload}.

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.
