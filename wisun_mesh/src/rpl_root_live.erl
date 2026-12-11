%%% Live check against Cooja (not part of rebar3 eunit).
%%%
%%% Run sim/br_cooja.csc with the Serial Socket on port 60001 and
%%% border-router.native NOT running, start the simulation, then in
%%% rebar3 shell:
%%%
%%%   rpl_root_live:run().
%%%
%%% Erlang becomes the RPL root, waits until nodes 2, 3 and 4 have
%%% joined (sent their DAOs), prints the parent table and pings node 4
%%% over three hops. Run it twice in the same simulation: the second
%%% root hears the nodes on the old version and moves to the next one,
%%% so they join again within seconds (v0.1.2b).
%%%
%%%   rpl_root_live:watch().
%%%
%%% Root with a 3-minute route lifetime (default_lifetime 3, unit 60 s)
%%% that prints the parent table each time it changes, for 8 minutes.
%%% Start the simulation fresh, wait until nodes 2, 3, 4 are in, then
%%% remove mote 4 in Cooja: its route is gone within about 3 minutes,
%%% while nodes 2 and 3 stay because they refresh their DAOs (v0.1.2a).
-module(rpl_root_live).

-export([run/0,
         run/2,
         watch/0,
         watch/4]).

-define(JOIN_TIMEOUT_S, 180).
-define(WATCH_S, 480).

run() ->
    run({127, 0, 0, 1}, 60001).

run(Host, Port) ->
    {ok, Pid} = rpl_root_server:start_link(Host, Port),
    try
        Nodes = [node_addr(N) || N <- [2, 3, 4]],
        case wait_joined(Pid, Nodes, ?JOIN_TIMEOUT_S, #{}) of
            {ok, Parents} ->
                print_parents(Parents),
                Result = rpl_root_server:ping(Pid, node_addr(4)),
                io:format("ping ~s: ~p~n", [addr(node_addr(4)), Result]),
                Result;
            {error, Parents} ->
                io:format("not all nodes joined within ~p s (is the simulation started?)~n",
                          [?JOIN_TIMEOUT_S]),
                print_parents(Parents),
                {error, not_joined}
        end
    after
        rpl_root_server:stop(Pid)
    end.

watch() ->
    watch({127, 0, 0, 1},
          60001,
          #{default_lifetime => 3, lifetime_unit => 60},
          ?WATCH_S).

watch(Host, Port, Opts, Seconds) ->
    {ok, Pid} = rpl_root_server:start_link(Host, Port, Opts),
    try
        io:format("route lifetime ~p x ~p s; watching for ~p s~n",
                  [maps:get(default_lifetime, Opts, 30),
                   maps:get(lifetime_unit, Opts, 60),
                   Seconds]),
        watch_loop(Pid, 0, Seconds, undefined)
    after
        rpl_root_server:stop(Pid)
    end.

%% once a second; print the table with the elapsed time when it changes
watch_loop(_Pid, T, Seconds, Seen) when T > Seconds ->
    Seen;
watch_loop(Pid, T, Seconds, Seen) ->
    Parents = rpl_root_server:parents(Pid),
    case Parents =:= Seen of
        true ->
            ok;
        false ->
            io:format("[~2..0b:~2..0b] ~p node(s)~n",
                      [T div 60, T rem 60, map_size(Parents)]),
            print_parents(Parents)
    end,
    timer:sleep(1000),
    watch_loop(Pid, T + 1, Seconds, Parents).

%% print the parent table each time it changes, until all Nodes are in
wait_joined(Pid, Nodes, Left, Seen) ->
    Parents = rpl_root_server:parents(Pid),
    Seen1 = case Parents =:= Seen of
                true ->
                    Seen;
                false ->
                    io:format("~p s left, ~p node(s) joined~n", [Left, map_size(Parents)]),
                    Parents
            end,
    case lists:all(fun(N) -> maps:is_key(N, Parents) end, Nodes) of
        true ->
            {ok, Parents};
        false when Left =< 0 ->
            {error, Parents};
        false ->
            timer:sleep(1000),
            wait_joined(Pid, Nodes, Left - 1, Seen1)
    end.

print_parents(Parents) ->
    io:format("parent table:~n"),
    lists:foreach(fun({T, P}) ->
                          io:format("  ~s -> ~s~n", [addr(T), addr(P)])
                  end,
                  lists:sort(maps:to_list(Parents))).

%% fd00::20N:N:N:N
node_addr(N) ->
    <<16#fd00:16, 0:48, 2, N, 0, N, 0, N, 0, N>>.

addr(<<A:16/binary>>) ->
    inet:ntoa(list_to_tuple([W || <<W:16>> <= A])).
