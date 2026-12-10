%%% UDP (RFC 768) decode, encode and checksum.
%%% Input is the payload of a lowpan:packet() whose next_header is 17
%%% (lowpan rebuilds the compressed UDP header into a plain one).
-module(udp).

-export([decode/1,
         encode/5,
         checksum/3,
         checksum_ok/1]).

-export_type([datagram/0]).

-define(NH_UDP, 17).

-type datagram() :: #{src_port := 0..16#ffff,
                      dst_port := 0..16#ffff,
                      length := 8..16#ffff,
                      checksum := 0..16#ffff,
                      data := binary()}.

-spec decode(binary()) -> {ok, datagram()} | {error, malformed}.
decode(<<SrcPort:16, DstPort:16, Len:16, Csum:16, Data/binary>>)
  when Len =:= 8 + byte_size(Data) ->
    {ok, #{src_port => SrcPort,
           dst_port => DstPort,
           length => Len,
           checksum => Csum,
           data => Data}};
decode(_Bin) ->
    {error, malformed}.

%% A UDP datagram with its checksum, ready to be the payload of a
%% lowpan:packet() with next_header 17.
%% Dst must be the final destination, as for checksum/3.
-spec encode(<<_:128>>, <<_:128>>, 0..16#ffff, 0..16#ffff, binary()) -> binary().
encode(Src, Dst, SrcPort, DstPort, Data) ->
    Len = 8 + byte_size(Data),
    Zero = <<SrcPort:16, DstPort:16, Len:16, 0:16, Data/binary>>,
    Csum = checksum(Src, Dst, Zero),
    <<SrcPort:16, DstPort:16, Len:16, Csum:16, Data/binary>>.

%% Checksum value for a UDP datagram, as if its checksum field were zero.
%% Dst must be the final destination (icmpv6:final_dst/1).
%% A result of 0 is sent as 16#ffff (RFC 768).
-spec checksum(<<_:128>>, <<_:128>>, binary()) -> 1..16#ffff.
checksum(Src, Dst, <<SrcPort:16, DstPort:16, Len:16, _Csum:16, Data/binary>>) ->
    Sum = ones_sum(<<Src/binary,
                     Dst/binary,
                     Len:32,
                     0:24,
                     ?NH_UDP,
                     SrcPort:16,
                     DstPort:16,
                     Len:16,
                     0:16,
                     Data/binary>>),
    case (bnot Sum) band 16#ffff of
        0 ->
            16#ffff;
        Csum ->
            Csum
    end.

%% True when the UDP checksum in a decoded lowpan packet is right.
-spec checksum_ok(lowpan:packet()) -> boolean().
checksum_ok(#{src := Src, payload := Datagram} = Packet) ->
    Dst = icmpv6:final_dst(Packet),
    Len = byte_size(Datagram),
    ones_sum(<<Src/binary,
               Dst/binary,
               Len:32,
               0:24,
               ?NH_UDP,
               Datagram/binary>>) =:= 16#ffff.

%%% internal (same as in icmpv6; to move into a shared module later)

ones_sum(Bin)
  when byte_size(Bin) rem 2 =:= 1 ->
    ones_sum(<<Bin/binary, 0>>);
ones_sum(Bin) ->
    fold(lists:sum([W || <<W:16>> <= Bin])).

fold(Sum)
  when Sum > 16#ffff ->
    fold((Sum band 16#ffff) + (Sum bsr 16));
fold(Sum) ->
    Sum.
