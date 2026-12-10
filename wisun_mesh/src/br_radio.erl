%%% Border router side of a slip-radio: sends IPv6 packets and hands
%%% received ones to its owner. Sits on top of slip_link.
%%%
%%% Owner messages:
%%%   {br_radio, Pid, {rx, Packet, MacSrc}}      a decoded lowpan:packet()
%%%   {br_radio, Pid, {rx_error, Reason, Frame}} a frame that did not decode
-module(br_radio).

-behaviour(gen_server).

-export([start_link/3,
         send/2,
         send/3,
         mac/1,
         stop/1]).

-export([init/1,
         handle_call/3,
         handle_cast/2,
         handle_info/2,
         terminate/2]).

-define(TX_TIMEOUT_MS, 2000).

-record(st,
        {link,
         owner,
         mac = undefined,
         sid = 0,
         seq = 0,
         pending = #{}}).

%%% API

start_link(Host, Port, Owner) ->
    gen_server:start_link(?MODULE, {Host, Port, Owner}, []).

%% Send Packet and wait for the radio's "!R" for it.
%% Status 0 is MAC_TX_OK (see Contiki-NG os/net/mac/mac.h).
-spec send(pid(), lowpan:packet()) ->
          {ok, Status :: byte(), Tx :: byte()} | {error, no_mac | timeout}.
send(Pid, Packet) ->
    send(Pid, Packet, ?TX_TIMEOUT_MS).

send(Pid, Packet, TimeoutMs) ->
    gen_server:call(Pid, {send, Packet, TimeoutMs}, TimeoutMs + 1000).

%% The radio's MAC address, once the "?M" handshake is done
-spec mac(pid()) -> mac154:addr() | undefined.
mac(Pid) ->
    gen_server:call(Pid, mac).

stop(Pid) ->
    gen_server:stop(Pid).

%%% gen_server

init({Host, Port, Owner}) ->
    {ok, Link} = slip_link:start_link(Host, Port, self()),
    {ok, #st{link = Link,
             owner = Owner}}.

handle_call(mac, _From, St) ->
    {reply, St#st.mac, St};
handle_call({send, _Packet, _TimeoutMs}, _From, #st{mac = undefined} = St) ->
    {reply, {error, no_mac}, St};
handle_call({send, Packet, TimeoutMs}, From, St) ->
    #st{link = Link,
        mac = Mac,
        sid = Sid,
        seq = Seq,
        pending = Pending} = St,
    ok = slip_link:send(Link, br_tx:command(Packet, Mac, Sid, Seq)),
    TRef = erlang:send_after(TimeoutMs, self(), {tx_timeout, Sid}),
    {noreply, St#st{sid = (Sid + 1) band 16#ff,
                    seq = (Seq + 1) band 16#ff,
                    pending = Pending#{Sid => {From, TRef}}}}.

handle_cast(_Msg, St) ->
    {noreply, St}.

handle_info({slip_link, Link, Cmd}, #st{link = Link} = St) ->
    {noreply, handle_cmd(Cmd, St)};
handle_info({tx_timeout, Sid}, #st{pending = Pending} = St) ->
    case maps:take(Sid, Pending) of
        {{From, _TRef}, Pending1} ->
            gen_server:reply(From, {error, timeout}),
            {noreply, St#st{pending = Pending1}};
        error ->
            {noreply, St}
    end;
handle_info(_Other, St) ->
    {noreply, St}.

terminate(_Reason, #st{link = Link}) ->
    %% the link is not stopped by a normal exit signal, so stop it here
    _ = catch slip_link:stop(Link),
    ok.

%%% internal

handle_cmd({mac, Mac}, St) ->
    St#st{mac = {long, Mac}};
handle_cmd({sent, Sid, Status, Tx}, #st{pending = Pending} = St) ->
    case maps:take(Sid, Pending) of
        {{From, TRef}, Pending1} ->
            _ = erlang:cancel_timer(TRef),
            gen_server:reply(From, {ok, Status, Tx}),
            St#st{pending = Pending1};
        error ->
            %% late reply, after a timeout
            St
    end;
handle_cmd({frame, Frame}, #st{owner = Owner} = St) ->
    Owner ! {br_radio, self(), rx(Frame)},
    St;
handle_cmd(_Other, St) ->
    St.

rx(Frame) ->
    case mac154:decode(Frame) of
        {ok, #{src := Src, dst := Dst, payload := Payload}} ->
            case lowpan:decode(Payload, Src, Dst) of
                {ok, Packet} ->
                    {rx, Packet, Src};
                {error, Reason} ->
                    {rx_error, Reason, Frame}
            end;
        {error, Reason} ->
            {rx_error, Reason, Frame}
    end.
