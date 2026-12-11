%%% Live check against Cooja and Mosquitto (not part of rebar3 eunit).
%%%
%%% Run sim/br_cooja_udp.csc with the Serial Socket on port 60001 and
%%% border-router.native NOT running, start the simulation, have
%%% Mosquitto on localhost:1883, watch it in another terminal:
%%%
%%%   mosquitto_sub -h localhost -t 'wisun/#' -v
%%%
%%% then in rebar3 shell:
%%%
%%%   wisun_mqtt_live:start().
%%%
%%% Erlang becomes the RPL root (rpl_root_server) and wisun_mqtt
%%% publishes wisun/status, wisun/node/<addr> for each node that joins and
%%% wisun/rx/<addr> for each "hello N" from the stock udp-clients. Send a
%%% datagram to a node from a third terminal:
%%%
%%%   mosquitto_pub -h localhost -t wisun/tx \
%%%     -m '{"to":"fd00::204:4:4:4","text":"hi from MQTT"}'
%%%
%%% and node 4 prints "Received response 'hi from MQTT' from
%%% fd00::201:1:1:1" in Cooja's Mote output.
%%%
%%%   wisun_mqtt_live:nodes().    the registry, as wisun/node/<addr> has it
%%%   wisun_mqtt_live:stop().     wisun/status goes to {"online":false}
-module(wisun_mqtt_live).

-export([start/0,
         start/2,
         nodes/0,
         stop/0]).

-define(KEY, {?MODULE, pids}).

start() ->
    start({127, 0, 0, 1}, 60001).

start(Host, Port) ->
    case persistent_term:get(?KEY, undefined) of
        undefined ->
            {ok, Root} = rpl_root_server:start_link(Host, Port),
            {ok, Mqtt} = wisun_mqtt:start_link(Root, #{}),
            %% not linked to the shell: an error typed in the shell
            %% does not take the root and the connector down with it
            true = unlink(Mqtt),
            true = unlink(Root),
            persistent_term:put(?KEY, {Root, Mqtt}),
            io:format("root and MQTT connector started; "
                      "watch with: mosquitto_sub -h localhost -t 'wisun/#' -v~n"),
            ok;
        {_Root, _Mqtt} ->
            {error, already_started}
    end.

%% the registry, one line per node
nodes() ->
    case persistent_term:get(?KEY, undefined) of
        undefined ->
            {error, not_started};
        {_Root, Mqtt} ->
            lists:foreach(fun(#{id := Id, parent := Parent, hops := Hops,
                                reachable := Reachable}) ->
                                  io:format("  ~s -> ~s  hops ~p  reachable ~p~n",
                                            [Id, Parent, Hops, Reachable])
                          end,
                          wisun_mqtt:nodes(Mqtt))
    end.

stop() ->
    case persistent_term:get(?KEY, undefined) of
        undefined ->
            {error, not_started};
        {Root, Mqtt} ->
            ok = wisun_mqtt:stop(Mqtt),
            ok = rpl_root_server:stop(Root),
            _ = persistent_term:erase(?KEY),
            ok
    end.
