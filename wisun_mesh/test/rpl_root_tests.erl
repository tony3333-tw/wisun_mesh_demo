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

%%% helpers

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
