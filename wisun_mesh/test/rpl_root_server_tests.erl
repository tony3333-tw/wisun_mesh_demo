%%% rpl_root_server against a fake radio (plain TCP listener); no Cooja.
-module(rpl_root_server_tests).

-include_lib("eunit/include/eunit.hrl").

-define(MAC, <<0, 1, 0, 1, 0, 1, 0, 1>>).
-define(NODE2, <<0, 2, 0, 2, 0, 2, 0, 2>>).

fake_radio_test_() ->
    {timeout, 20, fun fake_radio/0}.

fake_radio() ->
    {ok, Listen} = gen_tcp:listen(0, [binary,
                                      {active, false},
                                      {reuseaddr, true}]),
    {ok, Port} = inet:port(Listen),
    {ok, Pid} = rpl_root_server:start_link({127, 0, 0, 1},
                                           Port,
                                           #{imin => 100, doublings => 2}),
    {ok, Radio} = gen_tcp:accept(Listen, 2000),
    {ok, Asked} = gen_tcp:recv(Radio, 0, 2000),
    ?assertEqual(slip_codec:encode(<<"?M">>), Asked),

    %% no MAC yet: not a root
    ?assertEqual(#{}, rpl_root_server:parents(Pid)),
    ?assertEqual({error, no_root}, rpl_root_server:ping(Pid, n(2), 500)),

    %% 1. MAC in: the trickle timer sends the root DIO to ff02::1a
    ok = gen_tcp:send(Radio, slip_codec:encode(<<"!M", ?MAC/binary>>)),
    {Dio, C1} = wait_for(Radio,
                         slip_codec:new(),
                         fun(P) -> kind(P) =:= dio end),
    ?assertEqual(ll(1), maps:get(src, Dio)),
    ?assertEqual(ip("ff02::1a"), maps:get(dst, Dio)),

    %% 2. a DAO from node 2: learnt, and a DAO-ACK goes back
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(2), n(1))))),
    {Ack, C2} = wait_for(Radio, C1, fun(P) -> kind(P) =:= dao_ack end),
    ?assertEqual(n(2), maps:get(dst, Ack)),
    ?assertEqual(#{n(2) => n(1)}, rpl_root_server:parents(Pid)),

    %% 3. ping node 2: the echo request goes out, the reply comes back
    Self = self(),
    _ = spawn_link(fun() -> Self ! {ping, rpl_root_server:ping(Pid, n(2), 3000)} end),
    {Req, _C3} = wait_for(Radio, C2, fun(P) -> kind(P) =:= echo_request end),
    ?assertEqual(n(2), maps:get(dst, Req)),
    {ok, #{body := #{id := Id, seq := Seq, data := Data}}} =
        icmpv6:decode(maps:get(payload, Req)),
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(echo_reply(Id, Seq, Data)))),
    receive
        {ping, Result} ->
            ?assertMatch({ok, #{seq := Seq, checksum_ok := true}}, Result),
            {ok, #{from := From}} = Result,
            ?assertEqual(n(2), From)
    after 4000 ->
            ?assert(false)
    end,

    %% 4. no route to an unknown node
    ?assertEqual({error, no_route}, rpl_root_server:ping(Pid, n(9), 500)),

    ok = rpl_root_server:stop(Pid),
    ok = gen_tcp:close(Radio),
    ok = gen_tcp:close(Listen).

%%% the radio side

%% read "!S" commands until one carries a packet for which Pred is true
wait_for(Sock, Codec, Pred) ->
    {ok, Bin} = gen_tcp:recv(Sock, 0, 5000),
    {Frames, Codec1} = slip_codec:decode(Bin, Codec),
    Packets = [P || F <- Frames,
                    {send, _Id, _Attrs, Mac} <- [slip_cmd:decode(F)],
                    {ok, #{src := S, dst := D, payload := Pl}} <- [mac154:decode(Mac)],
                    {ok, P} <- [lowpan:decode(Pl, S, D)]],
    case [P || P <- Packets, Pred(P)] of
        [P | _] ->
            {P, Codec1};
        [] ->
            wait_for(Sock, Codec1, Pred)
    end.

%% a frame sent by node 2
frame(Packet) ->
    br_tx:frame(Packet, {long, ?NODE2}, 1).

kind(#{next_header := 58, payload := Payload}) ->
    case icmpv6:decode(Payload) of
        {ok, #{kind := K}} ->
            K;
        _ ->
            none
    end;
kind(_) ->
    none.

dao(Target, Root) ->
    Msg = #{type => 155,
            code => 2,
            checksum => 0,
            kind => dao,
            body => #{instance => 0,
                      ack_req => true,
                      flags => 0,
                      seq => 1,
                      dodag_id => undefined,
                      options => [{target, #{flags => 0, prefix_len => 128, prefix => Target}},
                                  {transit, #{external => false,
                                              flags => 0,
                                              path_control => 0,
                                              path_seq => 0,
                                              path_lifetime => 30,
                                              parent => Root}}]}},
    packet(Target, Root, icmpv6:encode(Target, Root, Msg)).

echo_reply(Id, Seq, Data) ->
    Msg = #{type => 129,
            code => 0,
            checksum => 0,
            kind => echo_reply,
            body => #{id => Id, seq => Seq, data => Data}},
    packet(n(2), n(1), icmpv6:encode(n(2), n(1), Msg)).

packet(Src, Dst, Payload) ->
    #{traffic_class => 0,
      flow_label => 0,
      hop_limit => 64,
      src => Src,
      dst => Dst,
      ext => [],
      next_header => 58,
      payload => Payload}.

n(N) ->
    <<16#fd00:16, 0:48, 2, N, 0, N, 0, N, 0, N>>.

ll(N) ->
    <<16#fe80:16, 0:48, 2, N, 0, N, 0, N, 0, N>>.

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.
