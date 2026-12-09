-module(icmpv6_tests).

-include_lib("eunit/include/eunit.hrl").

-define(REF, "test/captures/br_cooja_ref.pcap").

%% RPL DIS from node 2, received live from Cooja (same as lowpan_tests)
dis_live_test() ->
    Msg = <<155, 0, 101, 25, 0, 0>>,
    {ok, M} = icmpv6:decode(Msg),
    ?assertMatch(#{type := 155,
                   code := 0,
                   checksum := 16#6519,
                   kind := dis,
                   body := #{flags := 0, options := []}},
                 M),
    Packet = #{src => ip("fe80::202:2:2:2"),
               dst => ip("ff02::1a"),
               ext => [],
               payload => Msg},
    ?assert(icmpv6:checksum_ok(Packet)),
    ?assertEqual(16#6519,
                 icmpv6:checksum(ip("fe80::202:2:2:2"), ip("ff02::1a"), Msg)).

malformed_test() ->
    ?assertEqual({error, malformed}, icmpv6:decode(<<>>)),
    ?assertEqual({error, malformed}, icmpv6:decode(<<155, 1, 0>>)),
    %% DIO cut short inside the DODAG ID
    ?assertEqual({error, malformed},
                 icmpv6:decode(<<155, 1, 0, 0, 0, 240, 0, 128, 8, 0, 0, 0, 16#fd>>)).

unknown_type_test() ->
    ?assertMatch({ok, #{type := 1, kind := other, body := <<1, 2>>}},
                 icmpv6:decode(<<1, 0, 0, 0, 1, 2>>)).

%% Every reference packet decodes, and every checksum is right
%% (echo requests carry a source routing header: final_dst/1 matters).
ref_all_decode_test() ->
    Packets = ref_packets(),
    ?assertEqual(27, length(Packets)),
    ?assert(lists:all(fun(P) -> icmpv6:checksum_ok(P) end, Packets)),
    Kinds = [K || {ok, #{kind := K}} <- [icmpv6:decode(Pl)
                                         || #{payload := Pl} <- Packets]],
    ?assertEqual(27, length(Kinds)),
    ?assertEqual(#{dio => 11,
                   dao => 3,
                   dao_ack => 3,
                   echo_request => 5,
                   echo_reply => 5},
                 count(Kinds)).

%% DIOs sent by the border router (root, link-local fe80::201:1:1:1)
ref_dio_root_test() ->
    Root = [B || {P, #{kind := dio, body := B}} <- ref_msgs(),
                 maps:get(src, P) =:= ip("fe80::201:1:1:1")],
    ?assertEqual(4, length(Root)),
    lists:foreach(fun(B) ->
                          ?assertMatch(#{instance := 0,
                                         version := 240,
                                         rank := 128,
                                         grounded := false,
                                         mop := 1,
                                         dtsn := 240},
                                       B),
                          ?assertEqual(ip("fd00::201:1:1:1"),
                                       maps:get(dodag_id, B)),
                          ?assertEqual(ref_options(), maps:get(options, B))
                  end,
                  Root).

%% DIOs from node 2: infinite rank before it joins, then a real rank
ref_dio_node2_ranks_test() ->
    Ranks = [maps:get(rank, B)
             || {P, #{kind := dio, body := B}} <- ref_msgs(),
                maps:get(src, P) =:= ip("fe80::202:2:2:2")],
    ?assertEqual([16#ffff, 16#ffff, 16#ffff, 16#ffff, 326, 326, 319],
                 Ranks).

%% Non-storing DAOs: each node names itself and its parent
ref_dao_test() ->
    Daos = [B || {_P, #{kind := dao, body := B}} <- ref_msgs()],
    Pairs = [{T, Par} || #{options := [{target, #{prefix := T}},
                                       {transit, #{parent := Par}}]} <- Daos],
    ?assertEqual([{ip("fd00::202:2:2:2"), ip("fd00::201:1:1:1")},
                  {ip("fd00::203:3:3:3"), ip("fd00::202:2:2:2")},
                  {ip("fd00::204:4:4:4"), ip("fd00::203:3:3:3")}],
                 Pairs),
    lists:foreach(fun(B) ->
                          ?assertMatch(#{instance := 0,
                                         ack_req := true,
                                         seq := 16#f1,
                                         dodag_id := undefined},
                                       B)
                  end,
                  Daos).

%% DAO-ACKs go back down the source route to nodes 2, 3 and 4
ref_dao_ack_test() ->
    Acks = [{icmpv6:final_dst(P), B}
            || {P, #{kind := dao_ack, body := B}} <- ref_msgs()],
    ?assertEqual([ip("fd00::202:2:2:2"),
                  ip("fd00::203:3:3:3"),
                  ip("fd00::204:4:4:4")],
                 [D || {D, _} <- Acks]),
    lists:foreach(fun({_D, B}) ->
                          ?assertMatch(#{seq := 16#f1, status := 0}, B)
                  end,
                  Acks).

%% Ping fd00::1 -> node 4 (via 2 and 3): five requests, five replies
ref_echo_test() ->
    Msgs = ref_msgs(),
    Req = [{icmpv6:final_dst(P), B}
           || {P, #{kind := echo_request, body := B}} <- Msgs],
    Rep = [B || {_P, #{kind := echo_reply, body := B}} <- Msgs],
    ?assertEqual(lists:duplicate(5, ip("fd00::204:4:4:4")),
                 [D || {D, _} <- Req]),
    ?assertEqual([{16#b074, S} || S <- lists:seq(1, 5)],
                 [{I, S} || #{id := I, seq := S} <- Rep]),
    ?assertEqual([maps:get(data, B) || {_D, B} <- Req],
                 [maps:get(data, B) || B <- Rep]).

%%% helpers

ref_options() ->
    [{dodag_config, #{auth => false,
                      pcs => 0,
                      dio_int_doublings => 8,
                      dio_int_min => 12,
                      dio_redundancy => 0,
                      max_rank_increase => 1024,
                      min_hop_rank_increase => 128,
                      ocp => 1,
                      default_lifetime => 30,
                      lifetime_unit => 60}},
     {prefix_info, #{prefix_len => 64,
                     on_link => false,
                     autonomous => true,
                     router_addr => false,
                     valid_lifetime => 16#ffffffff,
                     preferred_lifetime => 16#ffffffff,
                     prefix => ip("fd00::")}}].

count(List) ->
    lists:foldl(fun(K, M) ->
                        maps:update_with(K, fun(N) -> N + 1 end, 1, M)
                end,
                #{},
                List).

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.

%% {lowpan packet, decoded ICMPv6 message}, in capture order
%% (all frames sent to the radio first, then all frames received)
ref_msgs() ->
    [{P, M} || P <- ref_packets(),
               {ok, M} <- [icmpv6:decode(maps:get(payload, P))]].

%% same pipeline as lowpan_tests
ref_packets() ->
    [P || {ok, P} <- [lowpan:decode(Payload, Src, Dst)
                      || #{payload := Payload,
                           src := Src,
                           dst := Dst} <- ref_mac()]].

ref_mac() ->
    #{to_radio := ToRadio,
      from_radio := FromRadio} = pcap_ref:streams(?REF),
    {Sent, _} = slip_codec:decode(ToRadio, slip_codec:new()),
    {Recv, _} = slip_codec:decode(FromRadio, slip_codec:new()),
    Cmds = [slip_cmd:decode(F) || F <- Sent ++ Recv],
    Frames = [F || {send, _Id, _Attrs, F} <- Cmds]
        ++ [F || {frame, F} <- Cmds],
    [M || {ok, M} <- [mac154:decode(F) || F <- Frames]].
