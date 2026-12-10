-module(trickle_tests).

-include_lib("eunit/include/eunit.hrl").

doubling_test() ->
    T0 = trickle:new(100, 3),
    ?assertEqual(100, trickle:interval(T0)),
    ?assertEqual(200, trickle:interval(trickle:next(T0))),
    T3 = trickle:next(trickle:next(trickle:next(T0))),
    ?assertEqual(800, trickle:interval(T3)),
    %% capped at Imin * 2^3
    ?assertEqual(800, trickle:interval(trickle:next(T3))).

reset_test() ->
    T3 = trickle:next(trickle:next(trickle:next(trickle:new(100, 3)))),
    ?assertEqual(100, trickle:interval(trickle:reset(T3))).

%% the send time is always in the second half of the interval
fire_at_test() ->
    T = trickle:new(100, 0),
    ?assertEqual(50, trickle:fire_at(T, 0.0)),
    ?assertEqual(99, trickle:fire_at(T, 0.9999)),
    ?assert(lists:all(fun(_) ->
                              F = trickle:fire_at(T, rand:uniform()),
                              F >= 50 andalso F < 100
                      end,
                      lists:seq(1, 1000))).

%% the root's DIO config: 2^12 ms, 8 doublings -> about 17.5 minutes
root_config_test() ->
    T = lists:foldl(fun(_, Acc) -> trickle:next(Acc) end,
                    trickle:new(4096, 8),
                    lists:seq(1, 20)),
    ?assertEqual(4096 * 256, trickle:interval(T)).
