-module(rpl_encode_tests).

-include_lib("eunit/include/eunit.hrl").

-define(CAPTURES, ["test/captures/br_cooja_ref.pcap",
                   "test/captures/br_cooja_udp.pcap"]).

%% The root DIO of the native border router, built from scratch
root_dio_test() ->
    Msg = #{type => 155,
            code => 1,
            checksum => 0,
            kind => dio,
            body => #{instance => 0,
                      version => 240,
                      rank => 128,
                      grounded => false,
                      mop => 1,
                      prf => 0,
                      dtsn => 240,
                      flags => 0,
                      dodag_id => ip("fd00::201:1:1:1"),
                      options => [{dodag_config,
                                   #{auth => false,
                                     pcs => 0,
                                     dio_int_doublings => 8,
                                     dio_int_min => 12,
                                     dio_redundancy => 0,
                                     max_rank_increase => 1024,
                                     min_hop_rank_increase => 128,
                                     ocp => 1,
                                     default_lifetime => 30,
                                     lifetime_unit => 60}},
                                  {prefix_info,
                                   #{prefix_len => 64,
                                     on_link => false,
                                     autonomous => true,
                                     router_addr => false,
                                     valid_lifetime => 16#ffffffff,
                                     preferred_lifetime => 16#ffffffff,
                                     prefix => ip("fd00::")}}]}},
    ?assertEqual(hex("9b01012100f0008008f00000fd000000000000000201000100010001"
                     "040e00080c00040000800001001e003c"
                     "081e4040ffffffffffffffff00000000fd000000000000000000000000000000"),
                 icmpv6:encode(ip("fe80::201:1:1:1"), ip("ff02::1a"), Msg)).

%% DAO-ACKs to nodes 2, 3 and 4, with their source routing headers
dao_ack_test() ->
    Root = ip("fd00::201:1:1:1"),
    N2 = ip("fd00::202:2:2:2"),
    N3 = ip("fd00::203:3:3:3"),
    N4 = ip("fd00::204:4:4:4"),
    Cases = [{[N2], "0300ff000000", "9b0375ab0000f100"},
             {[N2, N3], "0301991000000300030003000300", "9b0375a70000f100"},
             {[N2, N3, N4],
              "03029920000003000300030003040004000400040000",
              "9b0375a30000f100"}],
    lists:foreach(fun({Path, Srh, Ack}) ->
                          ?assertEqual({N2, hex(Srh)}, rpl_srh:encode(Path)),
                          Msg = #{type => 155,
                                  code => 3,
                                  checksum => 0,
                                  kind => dao_ack,
                                  body => #{instance => 0,
                                            seq => 16#f1,
                                            status => 0,
                                            dodag_id => undefined,
                                            options => []}},
                          ?assertEqual(hex(Ack),
                                       icmpv6:encode(Root, lists:last(Path), Msg))
                  end,
                  Cases).

%% Every ICMPv6 message in both captures: decode, encode, same bytes
ref_icmpv6_test() ->
    Packets = [P || #{next_header := 58} = P <- ref_packets()],
    ?assertEqual(101, length(Packets)),
    Bad = [P || #{src := Src, payload := Payload} = P <- Packets,
                {ok, Msg} <- [icmpv6:decode(Payload)],
                icmpv6:encode(Src, icmpv6:final_dst(P), Msg) =/= Payload],
    ?assertEqual([], Bad).

%% Every source routing header in both captures: hops, encode, same bytes
ref_srh_test() ->
    Srhs = [{Dst, Raw} || #{dst := Dst, ext := Ext} <- ref_packets(),
                          {routing, Raw} <- Ext],
    ?assertEqual(65, length(Srhs)),
    ?assertEqual([], [S || {Dst, Raw} = S <- Srhs,
                           rpl_srh:encode(rpl_srh:hops(Dst, Raw)) =/= {Dst, Raw}]).

srh_hops_test() ->
    N2 = ip("fd00::202:2:2:2"),
    ?assertEqual([N2], rpl_srh:hops(N2, hex("0300ff000000"))),
    ?assertEqual([N2, ip("fd00::203:3:3:3"), ip("fd00::204:4:4:4")],
                 rpl_srh:hops(N2, hex("03029920000003000300030003040004000400040000"))).

encode_other_test() ->
    Msg = #{type => 1, code => 4, checksum => 0, kind => other, body => <<0, 0, 0, 0, 1, 2>>},
    ?assertEqual(<<1, 4, 0, 0, 0, 0, 0, 0, 1, 2>>, icmpv6:encode(Msg)).

%%% helpers

hex(Str) ->
    binary:decode_hex(list_to_binary(Str)).

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.

%% decoded lowpan packets from both captures, both directions
ref_packets() ->
    lists:append([ref_packets(File) || File <- ?CAPTURES]).

ref_packets(File) ->
    #{to_radio := ToRadio,
      from_radio := FromRadio} = pcap_ref:streams(File),
    {Sent, _} = slip_codec:decode(ToRadio, slip_codec:new()),
    {Recv, _} = slip_codec:decode(FromRadio, slip_codec:new()),
    Cmds = [slip_cmd:decode(F) || F <- Sent ++ Recv],
    Frames = [F || {send, _Id, _Attrs, F} <- Cmds] ++ [F || {frame, F} <- Cmds],
    [P || {ok, #{src := S, dst := D, payload := Pl}} <- [mac154:decode(F) || F <- Frames],
          {ok, P} <- [lowpan:decode(Pl, S, D)]].
