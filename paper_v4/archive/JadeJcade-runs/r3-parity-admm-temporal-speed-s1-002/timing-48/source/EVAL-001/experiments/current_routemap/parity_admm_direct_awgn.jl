#!/usr/bin/env julia

module ParityADMMDirectAWGN

using JadeJcade
using Random

include(joinpath(@__DIR__, "parity_admm_awgn.jl"))
using .ParityADMMAWGN

const BASE = ParityADMMAWGN
const ADMM = BASE.ADMM
const CORE = JadeJcade.ReceiverCore
const ATTEMPT_ID = "R3-PARITY-ADMM-AWGN-002"
const CRC_BITS = 16
const PAYLOAD_BITS = BASE.K - CRC_BITS
const DIRECT_ITERATIONS = 200
const WARM_PAYLOAD_SEED = 29_999_999
const WARM_NOISE_SEED = 39_999_999
const ANCHOR_PAYLOAD_SEED = 30_000_000
const ANCHOR_NOISE_SEED = 40_000_000
const EVALUATION_PAYLOAD_SEED = 30_000_000
const EVALUATION_NOISE_SEED = 40_000_000

export ADMM, ANCHOR_NOISE_SEED, ANCHOR_PAYLOAD_SEED, ATTEMPT_ID,
       BASE, CRC_BITS, DIRECT_ITERATIONS, EVALUATION_NOISE_SEED,
       EVALUATION_PAYLOAD_SEED, PAYLOAD_BITS, WARM_NOISE_SEED,
       WARM_PAYLOAD_SEED, crc_acceptor, direct_penalized_decode,
       framed_information, heldout_frame, information_positions,
       two_stage_crc_decode

function information_positions(code)
    parity_bits = code.n - code.k
    [code.invperm[parity_bits + position] for position in 1:code.k]
end

function framed_information(code, word::AbstractVector{Bool})
    length(word) == code.n ||
        throw(ArgumentError("the hard word must match the code length"))
    BitVector(word[information_positions(code)])
end

function crc_acceptor(code)
    positions = information_positions(code)
    word -> CORE._frame_crc_valid(BitVector(word[positions]), CRC_BITS)
end

function heldout_frame(code, payload_seed::Integer, noise_seed::Integer;
                       esn0_db::Real=BASE.ESN0_DB)
    isfinite(esn0_db) || throw(ArgumentError("Es/N0 must be finite"))
    payload_count = code.k - CRC_BITS
    payload_count > 0 || error("the information block must contain a CRC and payload")
    payload = bitrand(MersenneTwister(Int(payload_seed)), payload_count)
    framed = CORE._frame_crc_append(payload, CRC_BITS)
    length(framed) == code.k ||
        error("payload and CRC do not fill the LDPC information block")
    word = BitVector(CORE._encode(code, framed))
    symbols = BASE.qpsk_symbols(word)
    noise_variance = 10.0^(-Float64(esn0_db) / 10.0)
    rng = MersenneTwister(Int(noise_seed))
    unit_noise = complex.(randn(rng, length(symbols)),
                          randn(rng, length(symbols))) ./ sqrt(2.0)
    received = symbols .+ sqrt(noise_variance) .* unit_noise
    channel = BASE.qpsk_channel_statistics(received)
    llr = clamp.(BASE.qpsk_llrs(received, noise_variance),
                 -BASE.LLR_CLIP, BASE.LLR_CLIP)
    information = information_positions(code)
    (; payload, framed, word, symbols, unit_noise, received, channel, llr,
       information,
       noise_variance, payload_seed=Int(payload_seed),
       noise_seed=Int(noise_seed),
       payload_sha256=BASE.sha256_values(payload),
       framed_sha256=BASE.sha256_values(framed),
       word_sha256=BASE.sha256_values(word),
       information_positions_sha256=BASE.sha256_values(Int64.(information)),
       unit_noise_sha256=BASE.sha256_values(unit_noise),
       received_sha256=BASE.sha256_values(received),
       llr_sha256=BASE.sha256_values(llr),
       channel_sha256=BASE.sha256_values(channel))
end

function direct_penalized_decode(plan::ADMM.ParityPlan,
                                 llr::AbstractVector{<:Real},
                                 accept_word::Function;
                                 iterations::Integer=DIRECT_ITERATIONS)
    ADMM.decode(plan, llr;
        rho=BASE.ADMM_RHO,
        alpha=BASE.PENALIZED_ALPHA,
        iterations,
        residual_tolerance=BASE.RESIDUAL_TOLERANCE,
        early_stop_on_accepted=true,
        accept_word)
end

function two_stage_crc_decode(plan::ADMM.ParityPlan,
                              llr::AbstractVector{<:Real},
                              accept_word::Function)
    lp = ADMM.decode(plan, llr;
        rho=BASE.ADMM_RHO,
        alpha=0.0,
        iterations=BASE.ADMM_ITERATIONS,
        residual_tolerance=BASE.RESIDUAL_TOLERANCE,
        early_stop_on_accepted=true,
        accept_word)
    penalized_used = !lp.accepted
    penalized = if penalized_used
        ADMM.decode(plan, llr;
            rho=BASE.ADMM_RHO,
            alpha=BASE.PENALIZED_ALPHA,
            iterations=BASE.ADMM_ITERATIONS,
            residual_tolerance=BASE.RESIDUAL_TOLERANCE,
            initial_relaxed=lp.relaxed,
            early_stop_on_accepted=true,
            accept_word)
    else
        nothing
    end
    final = penalized_used ? penalized : lp
    (; lp, penalized, penalized_used, final,
       bp_calls=lp.bp_calls + (penalized_used ? penalized.bp_calls : 0),
       minsum_calls=lp.minsum_calls +
           (penalized_used ? penalized.minsum_calls : 0),
       iterations_run=lp.iterations_run +
           (penalized_used ? penalized.iterations_run : 0))
end

end # module
