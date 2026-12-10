-module(br_tx_tests).

-include_lib("eunit/include/eunit.hrl").

-define(CAPTURES, ["test/captures/br_cooja_ref.pcap",
                   "test/captures/br_cooja_udp.pcap"]).
-define(BR, {long, <<0, 1, 0, 1, 0, 1, 0, 1>>}).

%% Every "!S" the native border router sent, rebuilt byte for byte
%% from its decoded IPv6 packet, session id and sequence number
ref_commands_test() ->
    Sent = ref_sent(),
    ?assertEqual(74, length(Sent)),
    Bad = [Original || {Original, {send, Sid, _Attrs, Frame} = Cmd} <- Sent,
                       not rebuilds(Original, Cmd, Sid, Frame)],
    ?assertEqual([], Bad).

next_hop_test() ->
    ?assertEqual({short, 16#ffff}, br_tx:next_hop(ip("ff02::1a"))),
    ?assertEqual({long, <<0, 2, 0, 2, 0, 2, 0, 2>>},
                 br_tx:next_hop(ip("fd00::202:2:2:2"))),
    ?assertEqual({long, <<0, 3, 0, 3, 0, 3, 0, 3>>},
                 br_tx:next_hop(ip("fe80::203:3:3:3"))).

%% Multicast: frame control 0x41d8, PAN 0xabcd, broadcast, no ACK request
multicast_frame_test() ->
    Frame = br_tx:frame(packet(ip("fe80::201:1:1:1"), ip("ff02::1a")), ?BR, 7),
    ?assertMatch(<<16#41, 16#d8, 7, 16#cd, 16#ab, 16#ff, 16#ff,
                   1, 0, 1, 0, 1, 0, 1, 0,
                   _/binary>>,
                 Frame),
    {ok, M} = mac154:decode(Frame),
    ?assertMatch(#{ack_req := false, dst := {short, 16#ffff}, src := ?BR}, M).

%% Unicast: frame control 0x61dc, long destination, ACK request
unicast_frame_test() ->
    Frame = br_tx:frame(packet(ip("fd00::201:1:1:1"), ip("fd00::202:2:2:2")), ?BR, 8),
    ?assertMatch(<<16#61, 16#dc, 8, 16#cd, 16#ab,
                   2, 0, 2, 0, 2, 0, 2, 0,
                   1, 0, 1, 0, 1, 0, 1, 0,
                   _/binary>>,
                 Frame),
    {ok, M} = mac154:decode(Frame),
    ?assertMatch(#{ack_req := true, dst := {long, <<0, 2, 0, 2, 0, 2, 0, 2>>}}, M).

%% Attributes are always MAC_SEQNO, MAC_ACK = 1, FRAME_TYPE = data
command_attrs_test() ->
    {send, 5, Attrs, _Frame} =
        br_tx:command(packet(ip("fe80::201:1:1:1"), ip("ff02::1a")), ?BR, 5, 42),
    ?assertEqual([{6, 42}, {7, 1}, {11, 1}], Attrs).

%%% helpers

rebuilds(Original, Cmd, Sid, Frame) ->
    {ok, #{src := BrMac, dst := MacDst, seq := Seq, payload := Payload}} =
        mac154:decode(Frame),
    {ok, P} = lowpan:decode(Payload, BrMac, MacDst),
    Rebuilt = br_tx:command(P, BrMac, Sid, Seq),
    Rebuilt =:= Cmd andalso slip_cmd:encode(Rebuilt) =:= Original.

packet(Src, Dst) ->
    #{traffic_class => 0,
      flow_label => 0,
      hop_limit => 64,
      src => Src,
      dst => Dst,
      ext => [],
      next_header => 58,
      payload => <<128, 0, 0, 0, 0, 1, 0, 1>>}.

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.

%% {SLIP frame bytes, decoded "!S"} for every "!S" in both captures
ref_sent() ->
    lists:append([ref_sent(File) || File <- ?CAPTURES]).

ref_sent(File) ->
    #{to_radio := ToRadio} = pcap_ref:streams(File),
    {Frames, _} = slip_codec:decode(ToRadio, slip_codec:new()),
    [{F, Cmd} || F <- Frames,
                 {send, _, _, _} = Cmd <- [slip_cmd:decode(F)]].
