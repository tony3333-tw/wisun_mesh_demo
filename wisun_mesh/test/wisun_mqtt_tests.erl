%%% wisun_mqtt: the pure helpers, and the server with a fake radio and
%%% no broker (the MQTT side is checked live in v0.2.0c).
-module(wisun_mqtt_tests).

-include_lib("eunit/include/eunit.hrl").

-define(MAC, <<0, 1, 0, 1, 0, 1, 0, 1>>).
-define(NODE2, <<0, 2, 0, 2, 0, 2, 0, 2>>).

%%% wisun/tx

tx_text_test() ->
    ?assertEqual({ok, {n(4), 5678, 8765, <<"hi">>}},
                 wisun_mqtt:parse_tx(<<"{\"to\":\"fd00::204:4:4:4\",\"text\":\"hi\"}">>)).

tx_ports_and_data_test() ->
    ?assertEqual({ok, {n(3), 1000, 2000, <<1, 2, 3>>}},
                 wisun_mqtt:parse_tx(<<"{\"to\":\"fd00::203:3:3:3\",\"data\":\"AQID\","
                                       "\"src_port\":1000,\"port\":2000}">>)).

tx_errors_test() ->
    ?assertEqual({error, no_to},
                 wisun_mqtt:parse_tx(<<"{\"text\":\"hi\"}">>)),
    ?assertEqual({error, no_text},
                 wisun_mqtt:parse_tx(<<"{\"to\":\"fd00::204:4:4:4\"}">>)),
    ?assertEqual({error, {bad_to, <<"node4">>}},
                 wisun_mqtt:parse_tx(<<"{\"to\":\"node4\",\"text\":\"hi\"}">>)),
    ?assertEqual({error, bad_port},
                 wisun_mqtt:parse_tx(<<"{\"to\":\"fd00::204:4:4:4\",\"text\":\"hi\",\"port\":70000}">>)),
    ?assertEqual({error, bad_json},
                 wisun_mqtt:parse_tx(<<"{\"to\":">>)),
    ?assertEqual({error, not_an_object},
                 wisun_mqtt:parse_tx(<<"[1,2]">>)).

%%% wisun/rx

rx_text_test() ->
    ?assertEqual(#{<<"from">> => <<"fd00::202:2:2:2">>,
                   <<"src_port">> => 8765,
                   <<"dst_port">> => 5678,
                   <<"text">> => <<"hello 3">>,
                   <<"hops">> => 1},
                 json:decode(wisun_mqtt:rx_json(n(2), 8765, 5678, <<"hello 3">>, 1))),
    %% UTF-8 text stays text
    Hi = <<"哈囉"/utf8>>,
    ?assertMatch(#{<<"text">> := Hi},
                 json:decode(wisun_mqtt:rx_json(n(2), 8765, 5678, Hi, 1))).

rx_data_test() ->
    ?assertEqual(#{<<"from">> => <<"fd00::204:4:4:4">>,
                   <<"src_port">> => 8765,
                   <<"dst_port">> => 5678,
                   <<"data">> => <<"AP8B">>,
                   <<"hops">> => null},
                 json:decode(wisun_mqtt:rx_json(n(4), 8765, 5678, <<0, 255, 1>>, undefined))).

%%% the server, no broker

no_broker_test_() ->
    {timeout, 20, fun no_broker/0}.

no_broker() ->
    {ok, _} = application:ensure_all_started(emqtt),
    %% a port nobody listens on: the broker is "down"
    {ok, Closed} = gen_tcp:listen(0, []),
    {ok, BrokerPort} = inet:port(Closed),
    ok = gen_tcp:close(Closed),

    {ok, Listen} = gen_tcp:listen(0, [binary,
                                      {active, false},
                                      {reuseaddr, true}]),
    {ok, Port} = inet:port(Listen),
    {ok, Root} = rpl_root_server:start_link({127, 0, 0, 1},
                                            Port,
                                            #{imin => 100,
                                              doublings => 2,
                                              startup_ms => 50}),
    {ok, Mqtt} = wisun_mqtt:start_link(Root, #{port => BrokerPort}),
    %% wisun_mqtt owns UDP 5678 now
    ?assertEqual({error, in_use}, rpl_root_server:udp_open(Root, 5678)),
    ?assertEqual([], wisun_mqtt:nodes(Mqtt)),

    {ok, Radio} = gen_tcp:accept(Listen, 2000),
    {ok, _Asked} = gen_tcp:recv(Radio, 0, 2000),
    ok = gen_tcp:send(Radio, slip_codec:encode(<<"!M", ?MAC/binary>>)),
    {_Dio, C1} = wait_for(Radio,
                          slip_codec:new(),
                          fun(P) -> kind(P) =:= dio end),

    %% a DAO from node 2: the registry has it, one hop from the root
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(dao(n(2), n(1))))),
    [Node] = wait_nodes(Mqtt, 1, 30),
    ?assertMatch(#{id := <<"fd00::202:2:2:2">>,
                   mac := <<"0002000200020002">>,
                   parent := <<"fd00::201:1:1:1">>,
                   hops := 1,
                   reachable := true},
                 Node),

    %% uplink with the broker down: dropped, nothing breaks
    ok = gen_tcp:send(Radio, slip_codec:encode(frame(hello(n(2), 5678, <<"hello 0">>)))),
    %% a bad wisun/tx: logged, nothing breaks
    Mqtt ! {publish, #{topic => <<"wisun/tx">>, payload => <<"{\"text\":\"no to\"}">>}},
    %% wisun/tx to node 2: a UDP datagram goes down to it
    Mqtt ! {publish, #{topic => <<"wisun/tx">>,
                       payload => <<"{\"to\":\"fd00::202:2:2:2\",\"text\":\"hi\"}">>}},
    {Down, _C2} = wait_for(Radio, C1, fun(P) -> maps:get(next_header, P) =:= 17 end),
    ?assertEqual(n(2), maps:get(dst, Down)),
    ?assertMatch({ok, #{src_port := 5678, dst_port := 8765, data := <<"hi">>}},
                 udp:decode(maps:get(payload, Down))),
    ?assertEqual(1, length(wisun_mqtt:nodes(Mqtt))),

    ok = wisun_mqtt:stop(Mqtt),
    ok = rpl_root_server:stop(Root),
    ok = gen_tcp:close(Radio),
    ok = gen_tcp:close(Listen).

%% poll wisun_mqtt:nodes/1 every 100 ms until it has N nodes
wait_nodes(Mqtt, N, 0) ->
    ?assertEqual(N, length(wisun_mqtt:nodes(Mqtt)));
wait_nodes(Mqtt, N, Tries) ->
    case wisun_mqtt:nodes(Mqtt) of
        Nodes when length(Nodes) =:= N ->
            Nodes;
        _ ->
            timer:sleep(100),
            wait_nodes(Mqtt, N, Tries - 1)
    end.

%%% the radio side (as in rpl_root_server_tests)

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

hello(Src, DstPort, Data) ->
    Payload = udp:encode(Src, n(1), 8765, DstPort, Data),
    (packet(Src, n(1), Payload))#{next_header := 17}.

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
