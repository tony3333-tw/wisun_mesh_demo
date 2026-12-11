-module(rpl_root_tests).

-include_lib("eunit/include/eunit.hrl").

-define(CAPTURES, ["test/captures/br_cooja_ref.pcap",
                   "test/captures/br_cooja_udp.pcap"]).
-define(BR, {long, <<0, 1, 0, 1, 0, 1, 0, 1>>}).

%% Same root DIO as the native border router sent
ref_dio_test() ->
    St = rpl_root:new(?BR),
    lists:foreach(fun(File) ->
                          Dios = [P || P <- to_radio(File), kind(P) =:= dio],
                          ?assert(length(Dios) >= 4),
                          ?assertEqual([], [P || P <- Dios, P =/= rpl_root:dio_packet(St)])
                  end,
                  ?CAPTURES).

%% The captured DAOs in, the captured DAO-ACKs out, field for field
ref_dao_test() ->
    lists:foreach(fun(File) ->
                          Daos = [P || P <- from_radio(File), kind(P) =:= dao],
                          Acks = [P || P <- to_radio(File), kind(P) =:= dao_ack],
                          ?assertEqual(3, length(Daos)),
                          {Sent, St} = feed(Daos, rpl_root:new(?BR)),
                          ?assertEqual(Acks, Sent),
                          ?assertEqual(#{n(2) => n(1), n(3) => n(2), n(4) => n(3)},
                                       rpl_root:parents(St)),
                          ?assertEqual({ok, [n(2), n(3), n(4)]}, rpl_root:route(n(4), St))
                  end,
                  ?CAPTURES).

route_test() ->
    St = (rpl_root:new(?BR))#{parents := #{n(2) => n(1), n(3) => n(2)}},
    ?assertEqual({ok, [n(2)]}, rpl_root:route(n(2), St)),
    ?assertEqual({ok, [n(2), n(3)]}, rpl_root:route(n(3), St)),
    ?assertEqual(error, rpl_root:route(n(9), St)),
    %% a loop that never reaches the root
    Loop = St#{parents := #{n(5) => n(6), n(6) => n(5)}},
    ?assertEqual(error, rpl_root:route(n(5), Loop)).

%% DAO without the K flag: learnt, no DAO-ACK
dao_no_ack_test() ->
    {Actions, St} = rpl_root:handle(dao(n(2), n(1), 30, false), rpl_root:new(?BR)),
    ?assertEqual([], Actions),
    ?assertEqual(#{n(2) => n(1)}, rpl_root:parents(St)).

%% No-Path DAO (path lifetime 0): the target is forgotten
no_path_dao_test() ->
    St0 = (rpl_root:new(?BR))#{parents := #{n(2) => n(1), n(3) => n(2)}},
    {_Actions, St} = rpl_root:handle(dao(n(3), n(2), 0, true), St0),
    ?assertEqual(#{n(2) => n(1)}, rpl_root:parents(St)).

%% Multicast DIS: the trickle timer answers; unicast DIS: a DIO back
dis_test() ->
    St = rpl_root:new(?BR),
    ?assertEqual({[reset_trickle], St}, rpl_root:handle(dis(ll(2), ip("ff02::1a")), St)),
    {[{send, Dio}], St} = rpl_root:handle(dis(ll(2), ll(1)), St),
    ?assertMatch(#{src := _, dst := _}, Dio),
    ?assertEqual(ll(1), maps:get(src, Dio)),
    ?assertEqual(ll(2), maps:get(dst, Dio)),
    ?assertEqual(dio, kind(Dio)),
    ?assert(icmpv6:checksum_ok(Dio)).

other_packets_test() ->
    St = rpl_root:new(?BR),
    Udp = #{traffic_class => 0,
            flow_label => 0,
            hop_limit => 64,
            src => n(2),
            dst => n(1),
            ext => [],
            next_header => 17,
            payload => <<1:16, 2:16, 8:16, 0:16>>},
    ?assertEqual({[], St}, rpl_root:handle(Udp, St)).

%% A route lasts lifetime * lifetime_unit: 30 * 60 s by default
lifetime_test() ->
    {_, St1} = rpl_root:handle(dao(n(2), n(1), 30, false), 1000, rpl_root:new(?BR)),
    ?assertEqual({[], St1}, rpl_root:expire(1000 + 1799999, St1)),
    {Gone, St2} = rpl_root:expire(1000 + 1800000, St1),
    ?assertEqual([n(2)], Gone),
    ?assertEqual(#{}, rpl_root:parents(St2)),
    ?assertEqual(error, rpl_root:route(n(2), St2)).

%% A new DAO for the same target starts its lifetime again
refresh_test() ->
    {_, St1} = rpl_root:handle(dao(n(2), n(1), 30, false), 0, rpl_root:new(?BR)),
    {_, St2} = rpl_root:handle(dao(n(2), n(1), 30, false), 1000000, St1),
    ?assertMatch({[], _}, rpl_root:expire(1800000, St2)),
    ?assertMatch({[_], _}, rpl_root:expire(2800000, St2)).

%% Path lifetime 16#ff never expires
infinite_test() ->
    {_, St1} = rpl_root:handle(dao(n(2), n(1), 16#ff, false), 0, rpl_root:new(?BR)),
    ?assertEqual({[], St1}, rpl_root:expire(1 bsl 50, St1)).

%% Only the expired targets go; a route through a gone parent fails
partial_expire_test() ->
    St0 = rpl_root:new(?BR),
    {_, St1} = rpl_root:handle(dao(n(2), n(1), 30, false), 0, St0),
    {_, St2} = rpl_root:handle(dao(n(3), n(2), 30, false), 0, St1),
    {_, St3} = rpl_root:handle(dao(n(4), n(3), 30, false), 600000, St2),
    {Gone, St4} = rpl_root:expire(1800000, St3),
    ?assertEqual(lists:sort([n(2), n(3)]), Gone),
    ?assertEqual(#{n(4) => n(3)}, rpl_root:parents(St4)),
    ?assertEqual(error, rpl_root:route(n(4), St4)),
    %% a No-Path DAO removes its expiry too
    {_, St5} = rpl_root:handle(dao(n(4), n(3), 0, false), 700000, St4),
    ?assertEqual({[], St5}, rpl_root:expire(1 bsl 50, St5)),
    ?assertEqual(#{}, rpl_root:parents(St5)).

%% Lifetime options go into the DIO config and set the route lifetime
lifetime_options_test() ->
    St0 = rpl_root:new(?BR, #{default_lifetime => 3, lifetime_unit => 60}),
    {ok, #{body := #{options := Opts}}} =
        icmpv6:decode(maps:get(payload, rpl_root:dio_packet(St0))),
    {dodag_config, Config} = lists:keyfind(dodag_config, 1, Opts),
    ?assertMatch(#{default_lifetime := 3, lifetime_unit := 60}, Config),
    {_, St1} = rpl_root:handle(dao(n(2), n(1), 3, false), 0, St0),
    ?assertMatch({[], _}, rpl_root:expire(179999, St1)),
    ?assertMatch({[_], _}, rpl_root:expire(180000, St1)),
    %% no options: the same DIO as new/1 (and as the native BR)
    ?assertEqual(rpl_root:dio_packet(rpl_root:new(?BR)),
                 rpl_root:dio_packet(rpl_root:new(?BR, #{}))).

%% Lollipop counters as in Contiki-NG (RFC 6550 7.2)
lollipop_test() ->
    ?assertEqual(241, rpl_root:lollipop_inc(240)),
    ?assertEqual(0, rpl_root:lollipop_inc(255)),
    ?assertEqual(6, rpl_root:lollipop_inc(5)),
    ?assertEqual(0, rpl_root:lollipop_inc(127)),
    ?assert(rpl_root:lollipop_greater(241, 240)),
    ?assertNot(rpl_root:lollipop_greater(240, 241)),
    ?assertNot(rpl_root:lollipop_greater(240, 240)),
    %% after the init region comes the circular one
    ?assert(rpl_root:lollipop_greater(0, 255)),
    ?assertNot(rpl_root:lollipop_greater(255, 0)),
    ?assert(rpl_root:lollipop_greater(3, 125)).

%% The multicast DIS a starting root sends
dis_packet_test() ->
    Dis = rpl_root:dis_packet(rpl_root:new(?BR)),
    ?assertEqual(ll(1), maps:get(src, Dis)),
    ?assertEqual(ip("ff02::1a"), maps:get(dst, Dis)),
    ?assertEqual(dis, kind(Dis)),
    ?assert(icmpv6:checksum_ok(Dis)).

%% Nothing heard while listening (a new network): version 240, the
%% same DIO as before
start_fresh_test() ->
    St0 = rpl_root:new(?BR),
    St = rpl_root:start(rpl_root:listen(St0)),
    ?assertEqual(rpl_root:dio_packet(St0), rpl_root:dio_packet(St)).

%% Nodes still on our version (or a newer one): the next version
start_after_restart_test() ->
    ?assertEqual(241, version_after([240])),
    ?assertEqual(246, version_after([245])),
    ?assertEqual(0, version_after([255])),
    %% the newest one heard counts
    ?assertEqual(243, version_after([240, 242, 241])),
    %% nodes on an older version repair from our DIO: no change
    ?assertEqual(240, version_after([239])),
    %% another DODAG is not ours
    St = rpl_root:listen(rpl_root:new(?BR)),
    {[], St1} = rpl_root:handle(node_dio(242, n(9)), St),
    ?assertEqual(240, dio_version(rpl_root:start(St1))).

%% While listening a DIS gets no answer; after start/1 it does
listen_dis_test() ->
    St = rpl_root:listen(rpl_root:new(?BR)),
    ?assertEqual({[], St}, rpl_root:handle(dis(ll(2), ip("ff02::1a")), St)),
    ?assertMatch({[reset_trickle], _},
                 rpl_root:handle(dis(ll(2), ip("ff02::1a")), rpl_root:start(St))),
    %% DIOs heard after start are ignored
    St2 = rpl_root:start(St),
    ?assertEqual({[], St2}, rpl_root:handle(node_dio(250, n(1)), St2)).

%% routes/1: parent and expiry per target; a refresh moves the expiry
routes_test() ->
    St0 = rpl_root:new(?BR),
    {_, St1} = rpl_root:handle(dao(n(2), n(1), 30, false), 0, St0),
    {_, St2} = rpl_root:handle(dao(n(3), n(2), 16#ff, false), 0, St1),
    ?assertEqual(#{n(2) => {n(1), 1800000},
                   n(3) => {n(2), infinity}},
                 rpl_root:routes(St2)),
    {_, St3} = rpl_root:handle(dao(n(2), n(1), 30, false), 5000, St2),
    ?assertEqual({n(1), 1805000}, maps:get(n(2), rpl_root:routes(St3))),
    ?assertEqual(#{}, rpl_root:routes(St0)).

%%% helpers

version_after(Versions) ->
    St = lists:foldl(fun(V, Acc) ->
                             {[], Acc1} = rpl_root:handle(node_dio(V, n(1)), Acc),
                             Acc1
                     end,
                     rpl_root:listen(rpl_root:new(?BR)),
                     Versions),
    dio_version(rpl_root:start(St)).

dio_version(St) ->
    {ok, #{body := #{version := V}}} =
        icmpv6:decode(maps:get(payload, rpl_root:dio_packet(St))),
    V.

%% a DIO from node 2 (rank 256) for DODAG Id
node_dio(Version, Id) ->
    Msg = #{type => 155,
            code => 1,
            checksum => 0,
            kind => dio,
            body => #{instance => 0,
                      version => Version,
                      rank => 256,
                      grounded => false,
                      mop => 1,
                      prf => 0,
                      dtsn => 240,
                      flags => 0,
                      dodag_id => Id,
                      options => []}},
    packet(ll(2), ip("ff02::1a"), icmpv6:encode(ll(2), ip("ff02::1a"), Msg)).

feed(Packets, St0) ->
    lists:foldl(fun(P, {Sent, St}) ->
                        {Actions, St1} = rpl_root:handle(P, St),
                        {Sent ++ [S || {send, S} <- Actions], St1}
                end,
                {[], St0},
                Packets).

kind(#{next_header := 58, payload := Payload}) ->
    {ok, #{kind := K}} = icmpv6:decode(Payload),
    K;
kind(_) ->
    none.

dao(Target, Parent, Lifetime, AckReq) ->
    Msg = #{type => 155,
            code => 2,
            checksum => 0,
            kind => dao,
            body => #{instance => 0,
                      ack_req => AckReq,
                      flags => 0,
                      seq => 7,
                      dodag_id => undefined,
                      options => [{target, #{flags => 0, prefix_len => 128, prefix => Target}},
                                  {transit, #{external => false,
                                              flags => 0,
                                              path_control => 0,
                                              path_seq => 0,
                                              path_lifetime => Lifetime,
                                              parent => Parent}}]}},
    packet(Target, n(1), icmpv6:encode(Target, n(1), Msg)).

dis(Src, Dst) ->
    Msg = #{type => 155,
            code => 0,
            checksum => 0,
            kind => dis,
            body => #{flags => 0, options => []}},
    packet(Src, Dst, icmpv6:encode(Src, Dst, Msg)).

packet(Src, Dst, Payload) ->
    #{traffic_class => 0,
      flow_label => 0,
      hop_limit => 64,
      src => Src,
      dst => Dst,
      ext => [],
      next_header => 58,
      payload => Payload}.

%% fd00::20N:N:N:N and fe80::20N:N:N:N
n(N) ->
    <<16#fd00:16, 0:48, 2, N, 0, N, 0, N, 0, N>>.

ll(N) ->
    <<16#fe80:16, 0:48, 2, N, 0, N, 0, N, 0, N>>.

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.

to_radio(File) ->
    packets(to_radio, File).

from_radio(File) ->
    packets(from_radio, File).

%% decoded lowpan packets in one direction, in capture order
packets(Dir, File) ->
    Streams = pcap_ref:streams(File),
    {Frames, _} = slip_codec:decode(maps:get(Dir, Streams), slip_codec:new()),
    Cmds = [slip_cmd:decode(F) || F <- Frames],
    Mac = [F || {send, _Id, _Attrs, F} <- Cmds] ++ [F || {frame, F} <- Cmds],
    [P || {ok, #{src := S, dst := D, payload := Pl}} <- [mac154:decode(F) || F <- Mac],
          {ok, P} <- [lowpan:decode(Pl, S, D)]].
