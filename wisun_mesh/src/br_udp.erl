%%% UDP ports at the root, as pure functions: which Erlang process
%%% owns which port, and whether a received packet goes to one of them.
%%% rpl_root_server keeps the registry and sends the messages.
-module(br_udp).

-export([new/0,
         open/3,
         close/2,
         owner/2,
         ports/2,
         down/2,
         rx/3]).

-export_type([registry/0]).

-type port_no() :: 0..16#ffff.
-type registry() :: #{port_no() => pid()}.

-spec new() -> registry().
new() ->
    #{}.

%% Pid owns Port; opening a port Pid already owns is fine
-spec open(port_no(), pid(), registry()) -> {ok, registry()} | {error, in_use}.
open(Port, Pid, Reg) ->
    case maps:find(Port, Reg) of
        error ->
            {ok, Reg#{Port => Pid}};
        {ok, Pid} ->
            {ok, Reg};
        {ok, _Other} ->
            {error, in_use}
    end.

-spec close(port_no(), registry()) -> registry().
close(Port, Reg) ->
    maps:remove(Port, Reg).

-spec owner(port_no(), registry()) -> {ok, pid()} | error.
owner(Port, Reg) ->
    maps:find(Port, Reg).

%% Ports owned by Pid, in order
-spec ports(pid(), registry()) -> [port_no()].
ports(Pid, Reg) ->
    lists:sort([Port || {Port, P} <- maps:to_list(Reg), P =:= Pid]).

%% Pid has died: all its ports close
-spec down(pid(), registry()) -> registry().
down(Pid, Reg) ->
    maps:filter(fun(_Port, P) -> P =/= Pid end, Reg).

%% A received packet goes to a port owner when it is UDP, its final
%% destination is Me (the root's address), its checksum is right and
%% its port is open; anything else is dropped.
-spec rx(lowpan:packet(), <<_:128>>, registry()) ->
          {deliver, pid(), {udp, <<_:128>>, port_no(), port_no(), binary()}}
              | drop.
rx(#{next_header := 17, src := Src, payload := Payload} = Packet, Me, Reg) ->
    case icmpv6:final_dst(Packet) =:= Me
        andalso udp:decode(Payload) of
        {ok, #{src_port := SrcPort, dst_port := DstPort, data := Data}} ->
            case udp:checksum_ok(Packet) andalso owner(DstPort, Reg) of
                {ok, Pid} ->
                    {deliver, Pid, {udp, Src, SrcPort, DstPort, Data}};
                _ ->
                    drop
            end;
        _ ->
            drop
    end;
rx(_Packet, _Me, _Reg) ->
    drop.
