module CRCParityConstraints

import JadeJcade

const Core = JadeJcade.ReceiverCore

export crc_constraints, framed_syndrome, constraints_satisfied

"""
Affine GF(2) form of the frame CRC-16 used by `Core._frame_crc_append`.

With `c0` the CRC of the all-zero payload and `col_i` the CRC change caused by
payload bit `i`, framed CRC bit `j` (MSB first) equals
`xor_i(payload_i * col_i[j]) xor c0[j]`.  Each CRC bit is therefore one parity
constraint over the framed-information coordinates: the payload coordinates
`framed_offset+i` with `col_i[j]=1`, plus CRC coordinate
`framed_offset+payload_bits+j`, with parity target `c0[j]`.

`syndromes[p]` holds, for framed position `p`, the constraints its flip
toggles; bit `16-j` of the `UInt16` corresponds to constraint `j`.
"""
function crc_constraints(; payload_bits::Integer, framed_offset::Integer,
                         crc_bits::Integer=16)
    crc_bits == 16 || throw(ArgumentError("only the frame CRC-16 is supported"))
    n = Int(payload_bits)
    n > 0 || throw(ArgumentError("payload length must be positive"))
    framed_offset >= 0 || throw(ArgumentError("framed offset must be nonnegative"))
    zero_crc = Core._frame_crc16_ccitt(falses(n))
    columns = Vector{UInt16}(undef, n)
    unit = falses(n)
    for i in 1:n
        unit[i] = true
        columns[i] = Core._frame_crc16_ccitt(unit) ⊻ zero_crc
        unit[i] = false
    end
    checks = Vector{Vector{Int}}(undef, 16)
    targets = falses(16)
    for j in 1:16
        shift = 16 - j
        members = Int[Int(framed_offset) + i for i in 1:n
                      if ((columns[i] >> shift) & 0x0001) == 0x0001]
        push!(members, Int(framed_offset) + n + j)
        checks[j] = members
        targets[j] = ((zero_crc >> shift) & 0x0001) == 0x0001
    end
    syndromes = Vector{UInt16}(undef, n + 16)
    syndromes[1:n] .= columns
    for j in 1:16
        syndromes[n + j] = UInt16(1) << (16 - j)
    end
    (; checks, targets, columns, zero_crc, syndromes, payload_bits=n,
       framed_offset=Int(framed_offset), framed_bits=n + 16)
end

"""Constraint syndrome (UInt16, bit 16-j for constraint j) of a framed word."""
function framed_syndrome(constraints, framed::AbstractVector{Bool})
    length(framed) == constraints.framed_bits || throw(DimensionMismatch(
        "framed word length differs from the CRC constraints"))
    syndrome = UInt16(0)
    @inbounds for p in eachindex(framed)
        framed[p] && (syndrome ⊻= constraints.syndromes[p])
    end
    target = UInt16(0)
    for j in 1:16
        constraints.targets[j] && (target |= UInt16(1) << (16 - j))
    end
    syndrome ⊻ target
end

"""True when every CRC constraint holds on the coded word."""
function constraints_satisfied(constraints, word::AbstractVector{Bool})
    all(xor(constraints.targets[j],
            isodd(count(position -> word[position], constraints.checks[j]))) == false
        for j in eachindex(constraints.checks))
end

end # module
