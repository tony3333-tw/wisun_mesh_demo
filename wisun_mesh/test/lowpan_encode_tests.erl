-module(lowpan_encode_tests).

-include_lib("eunit/include/eunit.hrl").

-define(CAPTURES, ["test/captures/br_cooja_ref.pcap",
                   "test/captures/br_cooja_udp.pcap"]).
-define(NODE1, {long, <<0, 1, 0, 1, 0, 1, 0, 1>>}).
-define(NODE2, {long, <<0, 2, 0, 2, 0, 2, 0, 2>>}).

%% Every frame the native border router sent: decode, encode, same bytes
ref_to_radio_test() ->
    Frames = ref_frames(to_radio),
    ?assertEqual(74, length(Frames)),
    ?assertEqual([], mismatches(Frames)).

%% Every frame the nodes sent: Contiki-NG's choices are the same
ref_from_radio_test() ->
    Frames = ref_frames(from_radio),
    ?assertEqual(81, length(Frames)),
    ?assertEqual([], mismatches(Frames)).

%% DIO to all RPL nodes: link-local source from the MAC, ff02::1a in one byte
dio_multicast_test() ->
    P = packet(#{src => ip("fe80::201:1:1:1"),
                 dst => ip("ff02::1a"),
                 next_header => 58,
                 payload => <<155, 1, 0, 0>>}),
    Bin = lowpan:encode(P, ?NODE1, {short, 16#ffff}),
    ?assertEqual(<<16#7a, 16#3b, 58, 16#1a, 155, 1, 0, 0>>, Bin),
    ?assertEqual({ok, P}, lowpan:decode(Bin, ?NODE1, {short, 16#ffff})).

%% Flow label and hop limit inline, 64-bit source IID inline (fd00::1)
echo_from_host_test() ->
    P = packet(#{flow_label => 16#7b8f0,
                 hop_limit => 63,
                 src => ip("fd00::1"),
                 dst => ip("fd00::202:2:2:2"),
                 ext => [{routing, <<3, 0, 16#ff, 0, 0, 0>>}],
                 next_header => 58,
                 payload => <<128, 0, 0, 0, 1, 2, 0, 1>>}),
    Bin = lowpan:encode(P, ?NODE1, ?NODE2),
    ?assertMatch(<<16#6c, 16#d7, 0, 0:4, 16#7b8f0:20, 63, _/binary>>, Bin),
    ?assertEqual({ok, P}, lowpan:decode(Bin, ?NODE1, ?NODE2)).

%% UDP: all four port forms come back the same
udp_ports_test() ->
    lists:foreach(fun({S, D, Nhc}) ->
                          P = packet(#{src => ip("fd00::202:2:2:2"),
                                       dst => ip("fd00::201:1:1:1"),
                                       next_header => 17,
                                       payload => <<S:16, D:16, 9:16, 16#abcd:16, "x">>}),
                          Bin = lowpan:encode(P, ?NODE2, ?NODE1),
                          ?assertMatch(<<_:3/binary, Nhc, _/binary>>, Bin),
                          ?assertEqual({ok, P}, lowpan:decode(Bin, ?NODE2, ?NODE1))
                  end,
                  [{8765, 5678, 16#f0},
                   {8765, 16#f034, 16#f1},
                   {16#f056, 5678, 16#f2},
                   {16#f0b3, 16#f0bc, 16#f3}]).

%% Other address forms: global prefix (no context), 16-bit IID,
%% unspecified source, the other multicast forms, DSCP
address_forms_test() ->
    Cases = [#{src => ip("2001:db8::1"), dst => ip("2001:db8::2")},
             #{src => ip("fd00::ff:fe00:5"), dst => ip("fe80::ff:fe00:6")},
             #{src => ip("::"), dst => ip("ff02::2")},
             #{src => ip("fe80::1"), dst => ip("ff05::1:3")},
             #{src => ip("fe80::1"), dst => ip("ff05::12:3456:789a")},
             #{src => ip("fe80::1"), dst => ip("ff1e::1234:5678:9abc:def0")},
             #{traffic_class => 16#b8, src => ip("fe80::1"), dst => ip("fe80::2")},
             #{traffic_class => 16#b9,
               flow_label => 5,
               src => ip("fe80::1"),
               dst => ip("fe80::2")}],
    lists:foreach(fun(Fields) ->
                          P = packet(Fields#{next_header => 58,
                                             payload => <<128, 0, 0, 0>>}),
                          Bin = lowpan:encode(P, ?NODE2, ?NODE1),
                          ?assertEqual({ok, P}, lowpan:decode(Bin, ?NODE2, ?NODE1))
                  end,
                  Cases).

%%% helpers

packet(Fields) ->
    maps:merge(#{traffic_class => 0,
                 flow_label => 0,
                 hop_limit => 64,
                 ext => []},
               Fields).

mismatches(Frames) ->
    [Payload || #{payload := Payload, src := Src, dst := Dst} <- Frames,
                {ok, P} <- [lowpan:decode(Payload, Src, Dst)],
                lowpan:encode(P, Src, Dst) =/= Payload].

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.

%% decoded MAC frames from both captures, in one direction
ref_frames(Dir) ->
    lists:append([ref_frames(Dir, File) || File <- ?CAPTURES]).

ref_frames(Dir, File) ->
    Streams = pcap_ref:streams(File),
    {Frames, _} = slip_codec:decode(maps:get(Dir, Streams), slip_codec:new()),
    Cmds = [slip_cmd:decode(F) || F <- Frames],
    Mac = [F || {send, _Id, _Attrs, F} <- Cmds] ++ [F || {frame, F} <- Cmds],
    [M || {ok, M} <- [mac154:decode(F) || F <- Mac]].
