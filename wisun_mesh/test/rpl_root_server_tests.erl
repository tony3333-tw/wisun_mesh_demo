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
                                           #{imin => 100, doublings => 2, startup_ms => 50}),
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
    %% nothing heard while listening: the first version, 240
    ?assertEqual(240, dio_version(Dio)),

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

%% UDP through the root: delivery to the port owner, and downlink
%% by source route
fake_udp_test_() ->
    {timeout, 20, fun fake_udp/0}.

fake_udp() ->
    {ok, Listen} = gen_tcp:listen(0, [binary,
                                      {active, false},
                                      {reuseaddr, true}]),
    {ok, Port} = inet:port(Listen),
    {ok, Pid} = rpl_root_server:start_link({127, 0, 0, 1},
                                           Port,
                                           #{imin => 100, doublings => 2, startup_ms => 50}),
    {ok, Radio} = gen_tcp:accept(Listen, 2000),
    {ok, _Asked} = gen_tcp:recv(Radio, 0, 2000),

    %% ports can be opened before the root exists; sending cannot
    ?assertEqual(ok, rpl_root_server:udp_open(Pid, 5678)),
    ?assertEqual({error, no_root},
                 rpl_root_server:udp_send(Pid, n(2), 5678, 8765, <<"x">>)),

    %% another process cannot take 5678
    Self = self(),
    _ = spawn_link(fun() -> Self ! {other, rpl_root_server:udp_open(Pid, 5678)} end),
    receive
        {other, Other} ->
            ?assertEqual({error, in_use}, Other)
    after 2000 ->
            ?assert(false)
    end,

    %% become the root; nodes 2, 3, 4 join as a chain 1 <- 2 <- 3 <- 4
    ok = gen_tcp:send(Radio, slip_codec:encode(<<"!M", ?MAC/binary>>)),
    {_Dio, C1} = wait_for(Radio,
                          slip_codec:new(),
                          fun(P) -> kind(P) =:= dio end),
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(2), n(1))))),
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(3), n(2), n(1))))),
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(4), n(3), n(1))))),
    {_Ack, C2} = wait_for(Radio,
                          C1,
                          fun(P) ->
                                  kind(P) =:= dao_ack
                                      andalso icmpv6:final_dst(P) =:= n(4)
                          end),
    ?assertEqual(#{n(2) => n(1), n(3) => n(2), n(4) => n(3)},
                 rpl_root_server:parents(Pid)),

    %% uplink: "hello 0" from node 4 to a closed port is dropped,
    %% "hello 1" to 5678 reaches this process
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(hello(n(4), 9999, <<"hello 0">>)))),
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(hello(n(4), 5678, <<"hello 1">>)))),
    receive
        {udp, _, _, _, _} = Up ->
            ?assertEqual({udp, n(4), 8765, 5678, <<"hello 1">>}, Up)
    after 3000 ->
            ?assert(false)
    end,

    %% downlink: the reply to node 4 goes to node 2 first, with a
    %% source route ending at node 4 and a right checksum
    ?assertEqual(ok, rpl_root_server:udp_send(Pid, n(4), 5678, 8765, <<"hello 1">>)),
    {Down, _C3} = wait_for(Radio, C2, fun(P) -> maps:get(next_header, P) =:= 17 end),
    ?assertEqual(n(1), maps:get(src, Down)),
    ?assertEqual(n(2), maps:get(dst, Down)),
    ?assertEqual(n(4), icmpv6:final_dst(Down)),
    ?assert(udp:checksum_ok(Down)),
    ?assertEqual({ok, #{src_port => 5678,
                        dst_port => 8765,
                        length => 15,
                        checksum => udp:checksum(n(1), n(4), maps:get(payload, Down)),
                        data => <<"hello 1">>}},
                 udp:decode(maps:get(payload, Down))),
    ?assertEqual({error, no_route},
                 rpl_root_server:udp_send(Pid, n(9), 5678, 8765, <<"x">>)),

    %% close: then another process can open the port; when it dies,
    %% the port is free again
    ?assertEqual(ok, rpl_root_server:udp_close(Pid, 5678)),
    Owner = spawn(fun() ->
                          Self ! {opened, rpl_root_server:udp_open(Pid, 5678)},
                          receive stop -> ok end
                  end),
    receive
        {opened, Opened} ->
            ?assertEqual(ok, Opened)
    after 2000 ->
            ?assert(false)
    end,
    ?assertEqual({error, in_use}, rpl_root_server:udp_open(Pid, 5678)),
    Owner ! stop,
    ?assertEqual(ok, open_retry(Pid, 5678, 20)),

    ok = rpl_root_server:stop(Pid),
    ok = gen_tcp:close(Radio),
    ok = gen_tcp:close(Listen).

%% Route lifetime: with a 1 s lifetime advertised in the DIO, a DAO's
%% route is gone a little over a second later
fake_expiry_test_() ->
    {timeout, 20, fun fake_expiry/0}.

fake_expiry() ->
    {ok, Listen} = gen_tcp:listen(0, [binary,
                                      {active, false},
                                      {reuseaddr, true}]),
    {ok, Port} = inet:port(Listen),
    {ok, Pid} = rpl_root_server:start_link({127, 0, 0, 1},
                                           Port,
                                           #{imin => 100,
                                             doublings => 2,
                                             default_lifetime => 1,
                                             lifetime_unit => 1,
                                             expire_check_ms => 100,
                                             startup_ms => 50}),
    {ok, Radio} = gen_tcp:accept(Listen, 2000),
    {ok, _Asked} = gen_tcp:recv(Radio, 0, 2000),
    ok = gen_tcp:send(Radio, slip_codec:encode(<<"!M", ?MAC/binary>>)),
    {Dio, C1} = wait_for(Radio,
                         slip_codec:new(),
                         fun(P) -> kind(P) =:= dio end),
    {ok, #{body := #{options := Opts}}} = icmpv6:decode(maps:get(payload, Dio)),
    {dodag_config, Config} = lists:keyfind(dodag_config, 1, Opts),
    ?assertMatch(#{default_lifetime := 1, lifetime_unit := 1}, Config),

    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(2), n(1), n(1), 1)))),
    {_Ack, _C2} = wait_for(Radio, C1, fun(P) -> kind(P) =:= dao_ack end),
    ?assertEqual(#{n(2) => n(1)}, rpl_root_server:parents(Pid)),
    ?assertEqual(ok, wait_empty(Pid, 30)),

    ok = rpl_root_server:stop(Pid),
    ok = gen_tcp:close(Radio),
    ok = gen_tcp:close(Listen).

%% poll the parent table every 100 ms until it is empty
wait_empty(_Pid, 0) ->
    timeout;
wait_empty(Pid, N) ->
    case rpl_root_server:parents(Pid) of
        Empty when map_size(Empty) =:= 0 ->
            ok;
        _ ->
            timer:sleep(100),
            wait_empty(Pid, N - 1)
    end.

%% Restart: the root sends a multicast DIS and listens; a node still on
%% version 240 answers, so the first root DIO has version 241
fake_restart_test_() ->
    {timeout, 20, fun fake_restart/0}.

fake_restart() ->
    {ok, Listen} = gen_tcp:listen(0, [binary,
                                      {active, false},
                                      {reuseaddr, true}]),
    {ok, Port} = inet:port(Listen),
    {ok, Pid} = rpl_root_server:start_link({127, 0, 0, 1},
                                           Port,
                                           #{imin => 100,
                                             doublings => 2,
                                             startup_ms => 1000}),
    {ok, Radio} = gen_tcp:accept(Listen, 2000),
    {ok, _Asked} = gen_tcp:recv(Radio, 0, 2000),
    ok = gen_tcp:send(Radio, slip_codec:encode(<<"!M", ?MAC/binary>>)),
    {Dis, C1} = wait_for(Radio,
                         slip_codec:new(),
                         fun(P) -> kind(P) =:= dis end),
    ?assertEqual(ll(1), maps:get(src, Dis)),
    ?assertEqual(ip("ff02::1a"), maps:get(dst, Dis)),

    ok = gen_tcp:send(Radio, slip_codec:encode(frame(node_dio(240)))),
    {Dio, _C2} = wait_for(Radio, C1, fun(P) -> kind(P) =:= dio end),
    ?assertEqual(241, dio_version(Dio)),

    ok = rpl_root_server:stop(Pid),
    ok = gen_tcp:close(Radio),
    ok = gen_tcp:close(Listen).

%% Route events: a subscriber hears each DAO as {route, ...} and each
%% expiry or No-Path DAO as {gone, ...}
fake_events_test_() ->
    {timeout, 20, fun fake_events/0}.

fake_events() ->
    {ok, Listen} = gen_tcp:listen(0, [binary,
                                      {active, false},
                                      {reuseaddr, true}]),
    {ok, Port} = inet:port(Listen),
    {ok, Pid} = rpl_root_server:start_link({127, 0, 0, 1},
                                           Port,
                                           #{imin => 100,
                                             doublings => 2,
                                             default_lifetime => 2,
                                             lifetime_unit => 1,
                                             expire_check_ms => 100,
                                             startup_ms => 50}),
    ?assertEqual(ok, rpl_root_server:subscribe(Pid)),
    {ok, Radio} = gen_tcp:accept(Listen, 2000),
    {ok, _Asked} = gen_tcp:recv(Radio, 0, 2000),
    ok = gen_tcp:send(Radio, slip_codec:encode(<<"!M", ?MAC/binary>>)),
    {_Dio, _C1} = wait_for(Radio,
                           slip_codec:new(),
                           fun(P) -> kind(P) =:= dio end),

    %% two DAOs: two route events, in order
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(2), n(1), n(1), 2)))),
    ?assertEqual({route, n(2), n(1)}, event(Pid)),
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(3), n(2), n(1), 2)))),
    ?assertEqual({route, n(3), n(2)}, event(Pid)),
    %% a refresh of node 2 is a route event too
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(2), n(1), n(1), 2)))),
    ?assertEqual({route, n(2), n(1)}, event(Pid)),
    %% No-Path DAO for node 3
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(3), n(2), n(1), 0)))),
    ?assertEqual({gone, n(3)}, event(Pid)),
    %% node 2 stops refreshing: gone after its 2 s lifetime
    ?assertEqual({gone, n(2)}, event(Pid)),

    ok = rpl_root_server:stop(Pid),
    ok = gen_tcp:close(Radio),
    ok = gen_tcp:close(Listen).

event(Pid) ->
    receive
        {rpl_root, Pid, Event} ->
            Event
    after 5000 ->
            timeout
    end.

%% the owner's 'DOWN' reaches the server a moment after it dies
open_retry(Pid, Port, 0) ->
    rpl_root_server:udp_open(Pid, Port);
open_retry(Pid, Port, N) ->
    case rpl_root_server:udp_open(Pid, Port) of
        ok ->
            ok;
        {error, in_use} ->
            timer:sleep(10),
            open_retry(Pid, Port, N - 1)
    end.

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
    dao(Target, Root, Root).

%% DAO for Target with Parent as its transit; in non-storing mode it
%% goes to the root
dao(Target, Parent, Root) ->
    dao(Target, Parent, Root, 30).

dao(Target, Parent, Root, Lifetime) ->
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
                                              path_lifetime => Lifetime,
                                              parent => Parent}}]}},
    packet(Target, Root, icmpv6:encode(Target, Root, Msg)).

dio_version(Dio) ->
    {ok, #{body := #{version := V}}} = icmpv6:decode(maps:get(payload, Dio)),
    V.

%% a DIO from node 2 (rank 256) for the root's DODAG
node_dio(Version) ->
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
                      dodag_id => n(1),
                      options => []}},
    packet(ll(2), ip("ff02::1a"), icmpv6:encode(ll(2), ip("ff02::1a"), Msg)).

%% a stock rpl-udp client datagram: from port 8765 to the root
hello(Src, DstPort, Data) ->
    Payload = udp:encode(Src, n(1), 8765, DstPort, Data),
    (packet(Src, n(1), Payload))#{next_header := 17}.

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
