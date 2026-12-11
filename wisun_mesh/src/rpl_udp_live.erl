%%% Live check against Cooja (not part of rebar3 eunit).
%%%
%%% Run sim/br_cooja_udp.csc with the Serial Socket on port 60001 and
%%% border-router.native NOT running, start the simulation, then in
%%% rebar3 shell:
%%%
%%%   rpl_udp_live:run().
%%%
%%% Erlang becomes the RPL root and opens UDP port 5678, like
%%% Contiki-NG's examples/rpl-udp/udp-server.c: each "hello N" from a
%%% stock udp-client is printed and sent back to it down a source
%%% route. Stops when nodes 2, 3 and 4 have each had 3 echoes, or
%%% after 180 s. In Cooja's Mote output, the nodes print
%%% "Received response 'hello N' from fd00::201:1:1:1".
-module(rpl_udp_live).

-export([run/0,
         run/2]).

-define(UDP_PORT, 5678).
-define(ECHOES, 3).
-define(TIMEOUT_S, 180).

run() ->
    run({127, 0, 0, 1}, 60001).

run(Host, Port) ->
    {ok, Pid} = rpl_root_server:start_link(Host, Port),
    try
        ok = rpl_root_server:udp_open(Pid, ?UDP_PORT),
        io:format("UDP port ~p open; echoing for up to ~p s~n",
                  [?UDP_PORT, ?TIMEOUT_S]),
        Nodes = [node_addr(N) || N <- [2, 3, 4]],
        Deadline = erlang:monotonic_time(millisecond) + ?TIMEOUT_S * 1000,
        Counts = echo(Pid, Nodes, Deadline, maps:from_keys(Nodes, 0)),
        print_counts(Counts),
        case lists:all(fun(N) -> maps:get(N, Counts) >= ?ECHOES end, Nodes) of
            true ->
                {ok, Counts};
            false ->
                io:format("not every node got ~p echoes within ~p s "
                          "(is the simulation started?)~n",
                          [?ECHOES, ?TIMEOUT_S]),
                {error, {timeout, Counts}}
        end
    after
        rpl_root_server:stop(Pid),
        flush()
    end.

%% echo each datagram back to its sender until every node has had
%% ?ECHOES echoes or the deadline passes
echo(Pid, Nodes, Deadline, Counts) ->
    Done = lists:all(fun(N) -> maps:get(N, Counts) >= ?ECHOES end, Nodes),
    Left = Deadline - erlang:monotonic_time(millisecond),
    case Done orelse Left =< 0 of
        true ->
            Counts;
        false ->
            receive
                {udp, Src, SrcPort, ?UDP_PORT, Data} ->
                    Reply = rpl_root_server:udp_send(Pid, Src, ?UDP_PORT, SrcPort, Data),
                    io:format("~s port ~p: ~s -> echo ~p~n",
                              [addr(Src), SrcPort, Data, Reply]),
                    Counts1 = case Reply of
                                  ok ->
                                      maps:update_with(Src, fun(C) -> C + 1 end, 1, Counts);
                                  _ ->
                                      Counts
                              end,
                    echo(Pid, Nodes, Deadline, Counts1)
            after Left ->
                    Counts
            end
    end.

print_counts(Counts) ->
    io:format("echoes sent:~n"),
    lists:foreach(fun({N, C}) ->
                          io:format("  ~s: ~p~n", [addr(N), C])
                  end,
                  lists:sort(maps:to_list(Counts))).

%% datagrams that came after the end must not stay in the shell's mailbox
flush() ->
    receive
        {udp, _, _, _, _} ->
            flush()
    after 0 ->
            ok
    end.

%% fd00::20N:N:N:N
node_addr(N) ->
    <<16#fd00:16, 0:48, 2, N, 0, N, 0, N, 0, N>>.

addr(<<A:16/binary>>) ->
    inet:ntoa(list_to_tuple([W || <<W:16>> <= A])).
