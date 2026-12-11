-module(node_registry_tests).

-include_lib("eunit/include/eunit.hrl").

%% a chain 1 <- 2 <- 3 <- 4, as in the live runs
chain() ->
    R0 = node_registry:new(n(1)),
    R1 = node_registry:route(n(2), n(1), 100, R0),
    R2 = node_registry:route(n(3), n(2), 110, R1),
    node_registry:route(n(4), n(3), 120, R2).

new_node_test() ->
    R = node_registry:route(n(2), n(1), 100, node_registry:new(n(1))),
    ?assertEqual({ok, #{parent => n(1),
                        first_seen => 100,
                        last_heard => 100,
                        reachable => true}},
                 node_registry:get(n(2), R)),
    ?assertEqual(error, node_registry:get(n(3), R)),
    ?assertEqual(1, node_registry:hops(n(2), R)).

hops_test() ->
    R = chain(),
    ?assertEqual([1, 2, 3], [node_registry:hops(n(N), R) || N <- [2, 3, 4]]),
    ?assertEqual([n(2), n(3), n(4)], node_registry:addrs(all, R)).

%% a refresh moves last_heard on, first_seen stays
refresh_test() ->
    R = node_registry:route(n(3), n(2), 300, chain()),
    ?assertMatch({ok, #{first_seen := 110, last_heard := 300}},
                 node_registry:get(n(3), R)).

%% a new parent: node 4 now hangs off node 2
parent_change_test() ->
    R = node_registry:route(n(4), n(2), 200, chain()),
    ?assertMatch({ok, #{parent := _}}, node_registry:get(n(4), R)),
    ?assertEqual(2, node_registry:hops(n(4), R)).

%% gone: kept, not reachable; its children have no hops either
gone_test() ->
    R = node_registry:gone(n(3), 400, chain()),
    ?assertMatch({ok, #{reachable := false, last_heard := 110, parent := _}},
                 node_registry:get(n(3), R)),
    ?assertEqual(undefined, node_registry:hops(n(3), R)),
    ?assertEqual(undefined, node_registry:hops(n(4), R)),
    ?assertEqual(1, node_registry:hops(n(2), R)),
    ?assertEqual([n(2), n(4)], node_registry:addrs(reachable, R)),
    %% gone for an unknown node changes nothing
    ?assertEqual(R, node_registry:gone(n(9), 400, R)),
    %% back again: reachable, first_seen kept
    R2 = node_registry:route(n(3), n(2), 500, R),
    ?assertMatch({ok, #{reachable := true, first_seen := 110, last_heard := 500}},
                 node_registry:get(n(3), R2)),
    ?assertEqual(3, node_registry:hops(n(4), R2)).

%% the JSON for wisun/node/<addr>
json_test() ->
    R = chain(),
    ?assertEqual(<<"fd00::204:4:4:4">>, node_registry:addr_text(n(4))),
    ?assertEqual(#{<<"id">> => <<"fd00::204:4:4:4">>,
                   <<"mac">> => <<"0004000400040004">>,
                   <<"parent">> => <<"fd00::203:3:3:3">>,
                   <<"hops">> => 3,
                   <<"first_seen">> => 120,
                   <<"last_heard">> => 120,
                   <<"reachable">> => true},
                 json:decode(node_registry:to_json(n(4), R))),
    Gone = node_registry:gone(n(4), 130, R),
    ?assertMatch(#{<<"hops">> := null, <<"reachable">> := false},
                 json:decode(node_registry:to_json(n(4), Gone))).

%%% helpers

%% fd00::20N:N:N:N
n(N) ->
    <<16#fd00:16, 0:48, 2, N, 0, N, 0, N, 0, N>>.
