%%% RPL source routing header (RFC 6554), in the raw form that lowpan
%%% keeps for a routing extension header: routing type, segments left,
%%% CmprI:4, CmprE:4, Pad:4, Reserved:20, addresses, padding.
%%% encode/1 makes the same choices as Contiki-NG's insert_srh_header()
%%% (os/net/routing/rpl-lite/rpl-ext-header.c).
-module(rpl_srh).

-export([encode/1,
         hops/2]).

-define(TYPE_SRH, 3).

%% Path = [FirstHop, ..., Destination]: the nodes from the root's child
%% down to the destination, root not included.
%% Returns {IPv6 destination (the first hop), raw routing header}.
%% A direct child still gets a header, with no addresses (RFC 6553).
-spec encode([<<_:128>>, ...]) -> {<<_:128>>, binary()}.
encode([FirstHop | Rest] = Path) ->
    Final = lists:last(Path),
    %% bytes every hop before the destination shares with the destination
    Cmpr = lists:min([15 | [common(H, Final) || H <- lists:droplast(Path)]]),
    Addrs = << <<(binary:part(H, Cmpr, 16 - Cmpr))/binary>> || H <- Rest >>,
    Len = 8 + byte_size(Addrs),
    Pad = (8 - Len rem 8) rem 8,
    {FirstHop,
     <<?TYPE_SRH,
       (length(Rest)),
       Cmpr:4,
       Cmpr:4,
       Pad:4,
       0:20,
       Addrs/binary,
       0:(Pad * 8)>>}.

%% The whole path [FirstHop, ..., Destination] from the IPv6 destination
%% and the raw header, as it was before any segment was used.
-spec hops(<<_:128>>, binary()) -> [<<_:128>>].
hops(Dst, <<?TYPE_SRH, SegLeft, CmprI:4, CmprE:4, Pad:4, _:20, Rest/binary>>) ->
    Addrs = binary:part(Rest, 0, byte_size(Rest) - Pad),
    [Dst | addrs(SegLeft, CmprI, CmprE, Dst, Addrs)].

addrs(0, _CmprI, _CmprE, _Dst, _Bin) ->
    [];
addrs(1, _CmprI, CmprE, Dst, Bin) ->
    [<<(binary:part(Dst, 0, CmprE))/binary, Bin/binary>>];
addrs(N, CmprI, CmprE, Dst, Bin) ->
    Size = 16 - CmprI,
    <<A:Size/binary, Rest/binary>> = Bin,
    [<<(binary:part(Dst, 0, CmprI))/binary, A/binary>>
     | addrs(N - 1, CmprI, CmprE, Dst, Rest)].

common(<<B, R1/binary>>, <<B, R2/binary>>) ->
    1 + common(R1, R2);
common(_, _) ->
    0.
