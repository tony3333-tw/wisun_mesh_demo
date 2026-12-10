-module(udp_tests).

-include_lib("eunit/include/eunit.hrl").

-define(REF, "test/captures/br_cooja_udp.pcap").
-define(NODE1, {long, <<0, 1, 0, 1, 0, 1, 0, 1>>}).
-define(NODE2, {long, <<0, 2, 0, 2, 0, 2, 0, 2>>}).

%% IPHC from node 2 to the root (both addresses from the MAC, context 0),
%% then the RPL hop-by-hop option, as in the capture
-define(HEAD, <<16#7e, 16#f7, 0, 16#e1, 6, 16#63, 4, 0, 0, 1, 16#46>>).

%% First UDP frame of the capture: node 2 -> root, "hello 0"
first_frame_test() ->
    Frame = <<(?HEAD)/binary,
              16#f0, 8765:16, 5678:16, 16#5565:16,
              "hello 0">>,
    {ok, P} = lowpan:decode(Frame, ?NODE2, ?NODE1),
    ?assertEqual(ip("fd00::202:2:2:2"), maps:get(src, P)),
    ?assertEqual(ip("fd00::201:1:1:1"), maps:get(dst, P)),
    ?assertEqual(17, maps:get(next_header, P)),
    ?assertEqual([{hop_by_hop, <<16#63, 4, 0, 0, 1, 16#46>>}],
                 maps:get(ext, P)),
    Payload = maps:get(payload, P),
    ?assertEqual(<<8765:16, 5678:16, 15:16, 16#5565:16, "hello 0">>, Payload),
    ?assertEqual({ok, #{src_port => 8765,
                        dst_port => 5678,
                        length => 15,
                        checksum => 16#5565,
                        data => <<"hello 0">>}},
                 udp:decode(Payload)),
    ?assert(udp:checksum_ok(P)),
    ?assertEqual(16#5565,
                 udp:checksum(maps:get(src, P), maps:get(dst, P), Payload)).

%% The other three port forms of UDP NHC (RFC 6282 section 4.3.3)
nhc_ports_test() ->
    ?assertEqual({16#1234, 16#f056},
                 ports(<<16#f1, 16#1234:16, 16#56, 0:16>>)),
    ?assertEqual({16#f056, 16#1234},
                 ports(<<16#f2, 16#56, 16#1234:16, 0:16>>)),
    ?assertEqual({16#f0b3, 16#f0bc},
                 ports(<<16#f3, 16#3c, 0:16>>)).

%% Elided checksum (C = 1) is not supported
nhc_checksum_elided_test() ->
    ?assertEqual({error, malformed},
                 lowpan:decode(<<(?HEAD)/binary, 16#f4, 1:16, 2:16, "x">>,
                               ?NODE2,
                               ?NODE1)).

udp_malformed_test() ->
    ?assertEqual({error, malformed}, udp:decode(<<1, 2, 3>>)),
    %% length field does not match the data
    ?assertEqual({error, malformed}, udp:decode(<<1:16, 2:16, 99:16, 0:16, "x">>)).

%% All 128 frames decode: 54 UDP, 74 ICMPv6; every checksum is right
ref_all_test() ->
    Packets = ref_packets(),
    ?assertEqual(128, length(Packets)),
    ?assertEqual(#{17 => 54, 58 => 74},
                 count([N || #{next_header := N} <- Packets])),
    ?assert(lists:all(fun udp:checksum_ok/1, udp_packets(Packets))),
    ?assert(lists:all(fun icmpv6:checksum_ok/1,
                      [P || #{next_header := 58} = P <- Packets])).

%% Stock rpl-udp clients: 8765 -> 5678 at the root, "hello N" in order
ref_uplink_test() ->
    Up = [{maps:get(src, P), D}
          || P <- udp_packets(ref_packets()),
             {ok, D} <- [udp:decode(maps:get(payload, P))]],
    ?assertEqual(54, length(Up)),
    ?assert(lists:all(fun({_S, #{src_port := 8765, dst_port := 5678}}) ->
                              true;
                         (_) ->
                              false
                      end,
                      Up)),
    ?assertEqual(hellos(19), data_from(ip("fd00::202:2:2:2"), Up)),
    ?assertEqual(hellos(16), data_from(ip("fd00::203:3:3:3"), Up)),
    ?assertEqual(hellos(16), data_from(ip("fd00::204:4:4:4"), Up)).

%% No server at the root: each datagram gets an ICMPv6 port unreachable
%% (type 1, code 4) back down the source route to its sender
ref_port_unreachable_test() ->
    Back = [icmpv6:final_dst(P)
            || #{next_header := 58, payload := <<1, 4, _/binary>>} = P
                   <- ref_packets()],
    ?assertEqual(#{ip("fd00::202:2:2:2") => 20,
                   ip("fd00::203:3:3:3") => 17,
                   ip("fd00::204:4:4:4") => 17},
                 count(Back)).

%% encode/5 builds the first UDP datagram of the capture byte for byte
encode_first_test() ->
    ?assertEqual(<<8765:16, 5678:16, 15:16, 16#5565:16, "hello 0">>,
                 udp:encode(ip("fd00::202:2:2:2"),
                            ip("fd00::201:1:1:1"),
                            8765,
                            5678,
                            <<"hello 0">>)).

%% A downlink reply (root -> node 4): decode gives the fields back,
%% and the checksum is right for the final destination
encode_round_trip_test() ->
    Src = ip("fd00::201:1:1:1"),
    Dst = ip("fd00::204:4:4:4"),
    Bin = udp:encode(Src, Dst, 5678, 8765, <<"hello 7">>),
    ?assertEqual({ok, #{src_port => 5678,
                        dst_port => 8765,
                        length => 15,
                        checksum => udp:checksum(Src, Dst, Bin),
                        data => <<"hello 7">>}},
                 udp:decode(Bin)),
    Packet = #{src => Src,
               dst => Dst,
               ext => [],
               payload => Bin},
    ?assert(udp:checksum_ok(Packet)).

%% All 54 captured datagrams re-encode byte for byte
ref_encode_test() ->
    Up = udp_packets(ref_packets()),
    ?assertEqual(54, length(Up)),
    lists:foreach(
      fun(#{src := Src, payload := Payload} = P) ->
              {ok, #{src_port := S,
                     dst_port := D,
                     data := Data}} = udp:decode(Payload),
              ?assertEqual(Payload,
                           udp:encode(Src, icmpv6:final_dst(P), S, D, Data))
      end,
      Up).

%%% helpers

ports(Nhc) ->
    {ok, P} = lowpan:decode(<<(?HEAD)/binary, Nhc/binary>>, ?NODE2, ?NODE1),
    {ok, #{src_port := S, dst_port := D}} = udp:decode(maps:get(payload, P)),
    {S, D}.

hellos(Last) ->
    [iolist_to_binary(io_lib:format("hello ~b", [N])) || N <- lists:seq(0, Last)].

data_from(Src, Up) ->
    [Data || {S, #{data := Data}} <- Up, S =:= Src].

udp_packets(Packets) ->
    [P || #{next_header := 17} = P <- Packets].

count(List) ->
    lists:foldl(fun(K, M) ->
                        maps:update_with(K, fun(N) -> N + 1 end, 1, M)
                end,
                #{},
                List).

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.

%% same pipeline as lowpan_tests, on the UDP capture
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
