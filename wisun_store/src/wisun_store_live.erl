%%% Live run of wisun_store (not part of rebar3 eunit).
%%%
%%% With wisun_mesh running (wisun_mqtt_live:start(), Cooja's
%%% sim/br_cooja_udp.csc) and Mosquitto on localhost:1883, in a second
%%% terminal:
%%%
%%%   cd ~/ddwisun/wisun_mesh_demo/wisun_store
%%%   rebar3 shell --sname wisun_store
%%%
%%%   wisun_store_live:start().    Mnesia tables in mnesia_data/, MQTT in,
%%%                                and the web page on http://localhost:18000
%%%   wisun_store_live:nodes().    wisun_node: one line per node
%%%   wisun_store_live:rx(10).     wisun_rx: the 10 newest messages
%%%   wisun_store_live:count().    how many messages are kept (at most 15 000)
%%%   wisun_store_live:stop().     web page and store stop; the tables stay on disk
-module(wisun_store_live).

-include("wisun_store.hrl").

-export([start/0,
         nodes/0,
         rx/1,
         count/0,
         stop/0]).

-define(KEY, {?MODULE, pid}).

start() ->
    case {node(), persistent_term:get(?KEY, undefined)} of
        {nonode@nohost, _} ->
            io:format("start the shell with: rebar3 shell --sname wisun_store~n"),
            {error, not_a_named_node};
        {_, undefined} ->
            {ok, Pid} = wisun_store:start_link(#{}),
            %% not linked to the shell
            true = unlink(Pid),
            persistent_term:put(?KEY, Pid),
            io:format("wisun_store on ~p, Mnesia in ~s~n",
                      [node(), mnesia:system_info(directory)]),
            case wisun_web:start() of
                {ok, Port} ->
                    io:format("web page: open http://localhost:~p~n", [Port]);
                {error, {no_yaws, Ebin}} ->
                    io:format("no web page: Yaws not found in ~s~n"
                              "(set yaws_ebin in config/sys.config)~n", [Ebin]);
                {error, Reason} ->
                    io:format("no web page: ~p~n", [Reason])
            end,
            ok;
        {_, _Pid} ->
            {error, already_started}
    end.

nodes() ->
    lists:foreach(fun(#wisun_node{id = Id, parent = Parent, hops = Hops,
                                  reachable = Reachable, last_heard = Last}) ->
                          io:format("  ~s -> ~s  hops ~p  reachable ~p  last_heard ~p~n",
                                    [Id, Parent, Hops, Reachable, Last])
                  end,
                  wisun_store_db:nodes()).

rx(N) ->
    lists:foreach(fun(#wisun_rx{from = From, text = Text, data = Data, hops = Hops, at = At}) ->
                          io:format("  ~p  ~s  hops ~p  ~s~n",
                                    [At, From, Hops, case Text of
                                                         undefined ->
                                                             <<"data:", Data/binary>>;
                                                         _ ->
                                                             Text
                                                     end])
                  end,
                  wisun_store_db:rx(N)).

count() ->
    wisun_store_db:rx_count().

stop() ->
    case persistent_term:get(?KEY, undefined) of
        undefined ->
            {error, not_started};
        Pid ->
            _ = wisun_web:stop(),
            ok = wisun_store:stop(Pid),
            _ = persistent_term:erase(?KEY),
            ok
    end.
