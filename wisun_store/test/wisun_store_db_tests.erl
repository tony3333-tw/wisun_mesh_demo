%%% wisun_store_db with ram_copies: MQTT payloads in, Mnesia rows out.
%%% No broker, nothing on disk.
-module(wisun_store_db_tests).

-include_lib("eunit/include/eunit.hrl").
-include("wisun_store.hrl").

%% the defaults: prefix <<"wisun">>, 15 000 messages kept
-define(OPTS, #store_opts{}).

db_test_() ->
    {setup,
     fun start/0,
     fun stop/1,
     [fun node_rows/0,
      fun rx_rows/0,
      fun trim_oldest/0,
      fun status_row/0,
      fun ignored/0]}.

start() ->
    stopped = mnesia:stop(),
    ok = wisun_store_db:init(ram_copies).

stop(_) ->
    stopped = mnesia:stop().

%% wisun/node/<addr> -> one row per node; a newer message replaces it
node_rows() ->
    ok = wisun_store_db:clear(),
    ok = wisun_store_db:handle(<<"wisun/node/fd00::204:4:4:4">>, node4(3, true), ?OPTS),
    ?assertEqual([#wisun_node{id = <<"fd00::204:4:4:4">>,
                              mac = <<"0004000400040004">>,
                              parent = <<"fd00::203:3:3:3">>,
                              hops = 3,
                              first_seen = 100,
                              last_heard = 120,
                              reachable = true}],
                 wisun_store_db:nodes()),
    %% gone: hops null becomes undefined
    ok = wisun_store_db:handle(<<"wisun/node/fd00::204:4:4:4">>, node4(null, false), ?OPTS),
    ?assertMatch([#wisun_node{hops = undefined, reachable = false}],
                 wisun_store_db:nodes()).

%% wisun/rx/<addr> -> one row per message, newest first when read
rx_rows() ->
    ok = wisun_store_db:clear(),
    ok = wisun_store_db:handle(<<"wisun/rx/fd00::202:2:2:2">>, hello(2, <<"hello 0">>), ?OPTS),
    ok = wisun_store_db:handle(<<"wisun/rx/fd00::203:3:3:3">>, hello(3, <<"hello 0">>), ?OPTS),
    ok = wisun_store_db:handle(<<"wisun/rx/fd00::202:2:2:2">>, hello(2, <<"hello 1">>), ?OPTS),
    ok = wisun_store_db:handle(<<"wisun/rx/fd00::204:4:4:4">>,
                               <<"{\"from\":\"fd00::204:4:4:4\",\"data\":\"AP8B\","
                                 "\"src_port\":8765,\"dst_port\":5678,\"hops\":null}">>,
                               ?OPTS),
    ?assertEqual(4, wisun_store_db:rx_count()),
    [Newest | _] = All = wisun_store_db:rx(10),
    ?assertMatch(#wisun_rx{from = <<"fd00::204:4:4:4">>,
                           text = undefined,
                           data = <<"AP8B">>,
                           hops = undefined},
                 Newest),
    ?assertEqual([<<"fd00::204:4:4:4">>, <<"fd00::202:2:2:2">>,
                  <<"fd00::203:3:3:3">>, <<"fd00::202:2:2:2">>],
                 [F || #wisun_rx{from = F} <- All]),
    ?assertMatch([#wisun_rx{src_port = 8765, dst_port = 5678}, _],
                 wisun_store_db:rx(2)).

%% beyond max_rx, the oldest messages go
trim_oldest() ->
    ok = wisun_store_db:clear(),
    Opts = #store_opts{max_rx = 5},
    [ok = wisun_store_db:handle(<<"wisun/rx/fd00::202:2:2:2">>,
                                hello(2, <<"hello ", (integer_to_binary(I))/binary>>),
                                Opts)
     || I <- lists:seq(0, 7)],
    ?assertEqual(5, wisun_store_db:rx_count()),
    ?assertEqual([<<"hello 7">>, <<"hello 6">>, <<"hello 5">>, <<"hello 4">>, <<"hello 3">>],
                 [T || #wisun_rx{text = T} <- wisun_store_db:rx(100)]).

%% wisun/status -> one row
status_row() ->
    ok = wisun_store_db:clear(),
    ?assertEqual(undefined, wisun_store_db:status()),
    ok = wisun_store_db:handle(<<"wisun/status">>, <<"{\"online\":true}">>, ?OPTS),
    ?assertMatch(#wisun_status{online = true}, wisun_store_db:status()),
    ok = wisun_store_db:handle(<<"wisun/status">>, <<"{\"online\":false}">>, ?OPTS),
    ?assertMatch(#wisun_status{online = false}, wisun_store_db:status()).

%% not kept: wisun/tx, another prefix (lora_mesh's mesh/), an empty
%% retained payload; bad JSON is an error, nothing is written
ignored() ->
    ok = wisun_store_db:clear(),
    ?assertEqual(ignore, wisun_store_db:handle(<<"wisun/tx">>, <<"{\"to\":\"x\"}">>, ?OPTS)),
    ?assertEqual(ignore, wisun_store_db:handle(<<"mesh/node/!a1b2c3d4">>, <<"{\"id\":\"x\"}">>, ?OPTS)),
    ?assertEqual(ignore, wisun_store_db:handle(<<"wisun/node/fd00::202:2:2:2">>, <<>>, ?OPTS)),
    ?assertEqual({error, bad_json}, wisun_store_db:handle(<<"wisun/rx/x">>, <<"{\"from\":">>, ?OPTS)),
    ?assertEqual({error, no_from}, wisun_store_db:handle(<<"wisun/rx/x">>, <<"{\"text\":\"hi\"}">>, ?OPTS)),
    ?assertEqual([], wisun_store_db:nodes()),
    ?assertEqual(0, wisun_store_db:rx_count()).

%%% helpers

node4(Hops, Reachable) ->
    iolist_to_binary(json:encode(#{id => <<"fd00::204:4:4:4">>,
                                   mac => <<"0004000400040004">>,
                                   parent => <<"fd00::203:3:3:3">>,
                                   hops => Hops,
                                   first_seen => 100,
                                   last_heard => 120,
                                   reachable => Reachable})).

hello(N, Text) ->
    From = <<"fd00::20", (integer_to_binary(N))/binary, ":",
             (integer_to_binary(N))/binary, ":",
             (integer_to_binary(N))/binary, ":",
             (integer_to_binary(N))/binary>>,
    iolist_to_binary(json:encode(#{from => From,
                                   text => Text,
                                   src_port => 8765,
                                   dst_port => 5678,
                                   hops => N - 1})).

%% the start-up map becomes a #store_opts{}; a typo in a key crashes
opts_test() ->
    ?assertEqual(#store_opts{}, wisun_store:opts(#{})),
    ?assertEqual(#store_opts{max_rx = 5, storage = ram_copies},
                 wisun_store:opts(#{max_rx => 5, storage => ram_copies})),
    ?assertError(function_clause, wisun_store:opts(#{max_rxx => 5})).
