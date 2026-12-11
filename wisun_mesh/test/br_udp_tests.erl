-module(br_udp_tests).

-include_lib("eunit/include/eunit.hrl").

-define(REF, "test/captures/br_cooja_udp.pcap").

registry_test() ->
    A = spawn(fun() -> ok end),
    B = spawn(fun() -> ok end),
    R0 = br_udp:new(),
    ?assertEqual(error, br_udp:owner(5678, R0)),
    {ok, R1} = br_udp:open(5678, A, R0),
    ?assertEqual({ok, A}, br_udp:owner(5678, R1)),
    %% the owner may open it again; someone else may not
    ?assertEqual({ok, R1}, br_udp:open(5678, A, R1)),
    ?assertEqual({error, in_use}, br_udp:open(5678, B, R1)),
    {ok, R2} = br_udp:open(9000, A, R1),
    {ok, R3} = br_udp:open(7000, B, R2),
    ?assertEqual([5678, 9000], br_udp:ports(A, R3)),
    ?assertEqual([7000], br_udp:ports(B, R3)),
    %% close one port; then B can have it
    R4 = br_udp:close(5678, R3),
    ?assertEqual(error, br_udp:owner(5678, R4)),
    {ok, R5} = br_udp:open(5678, B, R4),
    %% A dies: only its ports go
    R6 = br_udp:down(A, R5),
    ?assertEqual([], br_udp:ports(A, R6)),
    ?assertEqual([5678, 7000], br_udp:ports(B, R6)).

%% All 54 captured "hello N" datagrams go to the owner of 5678
ref_deliver_test() ->
    Me = ip("fd00::201:1:1:1"),
    {ok, Reg} = br_udp:open(5678, self(), br_udp:new()),
    Out = [br_udp:rx(P, Me, Reg) || P <- ref_packets()],
    Delivered = [Msg || {deliver, Pid, Msg} <- Out, Pid =:= self()],
    ?assertEqual(54, length(Delivered)),
    ?assertEqual(54 + 74, length(Out)),
    ?assertEqual({udp, ip("fd00::202:2:2:2"), 8765, 5678, <<"hello 0">>},
                 hd(Delivered)),
    ?assert(lists:all(fun({udp, _Src, 8765, 5678, <<"hello ", _/binary>>}) ->
                              true;
                         (_) ->
                              false
                      end,
                      Delivered)).

%% Dropped: port not open, not for the root, bad checksum, not UDP
drop_test() ->
    Me = ip("fd00::201:1:1:1"),
    {ok, Reg} = br_udp:open(5678, self(), br_udp:new()),
    [First | _] = Udp = [P || #{next_header := 17} = P <- ref_packets()],
    ?assertMatch({deliver, _, _}, br_udp:rx(First, Me, Reg)),
    ?assertEqual(drop, br_udp:rx(First, Me, br_udp:new())),
    ?assertEqual(drop, br_udp:rx(First, ip("fd00::209:9:9:9"), Reg)),
    #{payload := <<Head:6/binary, Csum:16, Data/binary>>} = First,
    Bad = First#{payload := <<Head/binary, (Csum bxor 1):16, Data/binary>>},
    ?assertEqual(drop, br_udp:rx(Bad, Me, Reg)),
    Icmp = [P || #{next_header := 58} = P <- ref_packets()],
    ?assertEqual([drop], lists:usort([br_udp:rx(P, Me, Reg) || P <- Icmp])),
    ?assertEqual(54, length(Udp)).

%%% helpers

ip(Str) ->
    {ok, T} = inet:parse_address(Str),
    << <<W:16>> || W <- tuple_to_list(T) >>.

%% same pipeline as udp_tests, on the UDP capture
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
