module PFFTDiagnostics

using JunaCore
using LinearAlgebra
using Statistics

export candidates, current_controls, partial_fft_variants

const J = JunaCore.Juna
const RELATIVE_RIDGE = 1e-3

# The graph and encoder matrices are read-only here. Share that large object,
# while giving each candidate fresh layout/scratch/trace fields. _code may
# replace the clone's code field, but never modifies the caller's cached graph.
function _clone(m::J.Modulation)
    clone = J.Modulation()
    for name in fieldnames(J.Modulation)
        name in (:layout,:bp_scratch,:receiver_trace) && continue
        setfield!(clone,name,getfield(m,name))
    end
    clone
end

# Solve the rectangular augmented system directly, avoiding normal equations.
function _qr_weights(Y::AbstractMatrix, x::AbstractVector, ridge::Real)
    size(Y,1) == length(x) || throw(DimensionMismatch("one target per pilot row is required"))
    size(Y,1)>0 && size(Y,2)>0 || throw(ArgumentError("pilot matrix must be nonempty"))
    isfinite(ridge) && ridge>0 || throw(ArgumentError("ridge must be finite and positive"))
    all(isfinite,Y) && all(isfinite,x) || throw(ArgumentError("pilot observations must be finite"))
    P = size(Y,2)
    augmented = vcat(ComplexF64.(Y), sqrt(ridge)*Matrix{ComplexF64}(I,P,P))
    qr(augmented) \ vcat(ComplexF64.(x), zeros(ComplexF64,P))
end

function _fit(m, layout, parts, positions, solver)
    P = m.partial_fft_parts
    # permutedims deliberately does not conjugate the received observations.
    Y = permutedims(parts[:,layout.pilot_idx[positions]])
    x = layout.pilot_syms[positions]
    energy = sum(abs2,Y)/P
    ridge = solver === :relative ? max(eps(Float64), RELATIVE_RIDGE*energy) : J._RIDGE
    weights = if solver === :unity
        ones(ComplexF64,P)
    elseif solver === :existing
        g = zeros(ComplexF64,P)
        J._fit_branch_weights!(g,zeros(ComplexF64,P,P),zeros(ComplexF64,P),m,
            parts,layout.pilot_idx,layout.pilot_syms,positions)
        g
    elseif solver in (:qr,:relative)
        _qr_weights(Y,x,ridge)
    else
        throw(ArgumentError("unknown diagnostic solver $solver"))
    end
    singular_values = svdvals(Y)
    tolerance = max(size(Y)...)*eps(Float64)*maximum(singular_values)
    numerical_rank = count(>(tolerance),singular_values)
    # This is cond(Y), not cond(Y'Y). Missing means numerically rank deficient,
    # never a finite substitute for a singular/ill-conditioned pilot matrix.
    condition_number = numerical_rank == P ? first(singular_values)/last(singular_values) : nothing
    stats = (; pilot_count=length(positions), ridge=solver===:unity ? 0.0 : ridge,
        gram_energy=energy, numerical_rank, condition_number, singular_values,
        weight_norm=norm(weights), weights_real=real.(weights), weights_imag=imag.(weights),
        training_pilot_mse=mean(abs2,Y*weights-x))
    weights,stats
end

function _combine(m, layout, parts, solver; positions=collect(eachindex(layout.pilot_idx)))
    carriers = zeros(ComplexF64,Int(m.nc))
    weights = Matrix{ComplexF64}(undef,m.partial_fft_parts,length(layout.bands))
    reports = NamedTuple[]
    for (band_index,band) in enumerate(layout.bands)
        local_positions = [i for i in positions if layout.band_ids[layout.pilot_idx[i]]==band_index]
        length(local_positions)>=m.partial_fft_parts ||
            throw(ArgumentError("every diagnostic band needs at least one pilot per branch"))
        g,stats = _fit(m,layout,parts,local_positions,solver)
        weights[:,band_index] .= g
        push!(reports,merge((;band=band_index),stats))
        for k in band
            for p in 1:m.partial_fft_parts
                carriers[k] += parts[p,k]*g[p]
            end
        end
    end
    (; carriers,weights,reports)
end

# Fixed pilot-only split: every fifth pilot in the global ordered pilot list.
# The same validation tones are used at both six and twelve bands. Reject a
# geometry that cannot support this split, rather than changing its held-out set.
function _pilot_split(m, layout)
    heldout = collect(5:5:length(layout.pilot_idx))
    training = setdiff(collect(eachindex(layout.pilot_idx)),heldout)
    for (band_index,_) in enumerate(layout.bands)
        count(i -> layout.band_ids[layout.pilot_idx[i]]==band_index,training) >=
            m.partial_fft_parts || throw(ArgumentError(
                "global every-fifth-pilot holdout leaves too few training pilots in a diagnostic band"))
    end
    training,heldout
end

function _training_layout(layout,training)
    J._Layout(layout.signature,layout.active,layout.pilot_idx[training],layout.data_idx,
        layout.pilot_syms[training],layout.bands,layout.band_ids,layout.active_rank,
        layout.coded_idx,layout.bit_indices)
end

function _heldout_equalized(m,layout,parts,solver)
    training,heldout = _pilot_split(m,layout)
    combined = _combine(m,layout,parts,solver;positions=training)
    # Removing these pilots from the interpolation grid is essential: otherwise
    # each held-out pilot is returned to its target by construction.
    equalized = J._residual_pilot_equalize(m,_training_layout(layout,training),combined.carriers)
    values = equalized[layout.pilot_idx[heldout]]
    mse = isempty(heldout) ? nothing : mean(abs2,values-layout.pilot_syms[heldout])
    (; mse, values, weights=combined.weights, count=length(heldout),
        training_carriers=layout.pilot_idx[training],heldout_carriers=layout.pilot_idx[heldout])
end

const VARIANT_SETTINGS = (
    ("unity_weights_6bands", :unity, 6),
    ("qr_absolute_ridge_6bands", :qr, 6),
    ("qr_absolute_ridge_12bands", :qr, 12),
    ("qr_relative_ridge_6bands", :relative, 6),
)

function _current_linear_equalized(m,layouts,observations;standard=false,predictions=nothing)
    if standard
        return [J._residual_pilot_equalize(m,layout,J._sum_branches(parts))
                for (layout,parts) in zip(layouts,observations)]
    elseif m.partial_fft_combiner === :anchored
        weights=J._frame_anchored_weights(m,layouts,observations;diagnostics=predictions)
        return [J._residual_pilot_equalize(m,layout,vec(transpose(w)*parts))
                for (layout,parts,w) in zip(layouts,observations,weights)]
    end
    [J._equalize_from_targets(m,parts,layout,layout.pilot_idx,layout.pilot_syms)
     for (layout,parts) in zip(layouts,observations)]
end

function _variant(base,code,observations,fs,variant,solver,nbands;standard=false)
    m = _clone(base)
    m.partial_fft_nbands = nbands
    m.layout = nothing
    layouts = J._frame_layouts(m,fs)
    all(l -> J._pilot_training_sufficient(m,l),layouts) ||
        throw(ArgumentError("not enough pilots for $nbands diagnostic bands"))
    equalizeds = Vector{ComplexF64}[]
    bands = NamedTuple[]
    holdout_splits = NamedTuple[]
    heldout_error = 0.0
    heldout_count = 0
    predictions = NamedTuple[]
    current_equalized = standard || solver === :existing ?
        _current_linear_equalized(m,layouts,observations;standard,predictions) : nothing
    for (symbol,(layout,parts)) in enumerate(zip(layouts,observations))
        combined = _combine(m,layout,parts,solver)
        response = combined.carriers[layout.pilot_idx]./layout.pilot_syms
        equalized = if current_equalized !== nothing
            current_equalized[symbol]
        else
            J._residual_pilot_equalize(m,layout,combined.carriers)
        end
        push!(equalizeds,equalized)
        for report in combined.reports
            positions = [i for i in eachindex(layout.pilot_idx)
                if layout.band_ids[layout.pilot_idx[i]]==report.band]
            push!(bands,merge((;symbol,minimum_pilot_response=minimum(abs,response[positions])),report))
        end
        held = _heldout_equalized(m,layout,parts,solver)
        if held.count>0
            heldout_error += held.count*held.mse
            heldout_count += held.count
        end
        push!(holdout_splits,(;symbol,training_carriers=held.training_carriers,
            heldout_carriers=held.heldout_carriers,heldout_mse=held.mse))
    end
    metrics,pilot_mse = J._frame_channel_metrics_from_equalized(m,code,layouts,equalizeds)
    all(isfinite,metrics) || throw(ArgumentError("diagnostic produced nonfinite channel metrics"))
    diagnostics = (; ofdm_symbols=length(layouts),codewords=1,partial_fft_parts=m.partial_fft_parts,
        partial_fft_nbands=nbands,solver=string(solver),
        ridge_kind=solver===:relative ? "relative_gram_energy" : solver===:unity ? "none" : "absolute",
        relative_ridge=solver===:relative ? RELATIVE_RIDGE : nothing,
        bands,holdout_splits,heldout_pilot_count=heldout_count,
        combiner_predictions=predictions,
        band_fit_scope="per-band diagnostic fit; current anchored metrics use the frame combiner",
        heldout_pilot_mse=heldout_count==0 ? nothing : heldout_error/heldout_count,
        holdout_policy="global every fifth pilot; identical across bands; excluded from fitting and response interpolation",
        fitted_pilot_mse=pilot_mse,
        fitted_pilot_mse_scope="in-sample after interpolation; not validation error",
        llr_clip_fraction=count(x -> abs(x)>=J._LLR_CLIP,metrics)/length(metrics),
        beta_floor=J._BETA_FLOOR,llr_clip=J._LLR_CLIP,decoder_calls=0,fallback_used=false)
    (;variant,receiver=standard ? "standard" : "partial_fft",
        metrics,bp_iterations=m.bp_iterations,diagnostics)
end

"""
    candidates(m, received, fs)

Six controlled front ends for a known-start, unsynchronized, frame-wide LDPC
waveform with configured pilot tones. The input modem must use six bands.
Twelve-band fits change only receiver processing; the transmitter and global
codeword mapping are unchanged. No payload, BP decoding or CRC decision is
used here. Callers own BP and exact-payload evaluation. The current anchored
control retains production pilot-prediction selection.

The relative-ridge variant uses `1e-3 * tr(Y'Y)/P` with an epsilon floor.
Held-out pilot errors are separate refits and never select output metrics.
All candidates retain the production post-equalization LLR convention so this
track changes combining only. Neither the input waveform nor modem is mutated.
"""
function candidates(m::J.Modulation,received::AbstractVector,fs::Real)
    m.ldpc_scope===:frame && m.pilot_placement in (:outer_comb, :before_encoding) && !m.sync ||
        throw(ArgumentError("diagnostics require a known-start frame with configured pilots and sync=false"))
    m.partial_fft_nbands==6 || throw(ArgumentError("the diagnostic control requires six bands"))
    base = _clone(m)
    base.mode = :pfft
    base.layout = nothing
    base.bp_scratch = nothing
    base.receiver_trace = nothing
    isvalid(base,J._rf_center_hz(base),fs) || throw(ArgumentError("invalid diagnostic modem configuration"))
    waveform = ComplexF64.(received)
    J._require_finite_waveform(waveform)
    length(waveform)>=J._frame_sample_count(base,fs) ||
        throw(ArgumentError("received waveform is shorter than the complete configured frame"))
    layouts = J._frame_layouts(base,fs)
    observations = J._frame_observations(base,waveform,length(layouts))
    code = J._code(base)
    [
        _variant(base,code,observations,fs,"current",:unity,6;standard=true),
        _variant(base,code,observations,fs,"current",:existing,6),
        (_variant(base,code,observations,fs,name,solver,nbands)
         for (name,solver,nbands) in VARIANT_SETTINGS)...,
    ]
end

function _current_control(method::J.Modulation, received, fs::Real, receiver)
    code = J._code(method)
    layouts = J._frame_layouts(method,fs)
    observations = J._frame_observations(method,received,length(layouts))
    predictions = NamedTuple[]
    equalizeds = _current_linear_equalized(method,layouts,observations;
        standard=method.mode === :standard,predictions)
    metrics,pilot_mse = J._frame_channel_metrics_from_equalized(method,code,layouts,equalizeds)
    diagnostics = (; stage=:current_linear_receiver,pilot_mse,combiner_predictions=predictions)
    all(isfinite,metrics) || throw(ArgumentError("current receiver produced nonfinite metrics"))
    (; variant="current",receiver,metrics,bp_iterations=method.bp_iterations,diagnostics)
end

function current_controls(methods, received::AbstractVector, fs::Real)
    length(methods) == 2 || throw(ArgumentError("two receiver controls are required"))
    waveform = J._require_finite_waveform(J._complex_waveform(received))
    [_current_control(method,waveform,fs,receiver)
     for (method,receiver) in zip(methods,("standard","partial_fft"))]
end

function partial_fft_variants(m::J.Modulation, received::AbstractVector, fs::Real)
    all = candidates(m,received,fs)
    all[3:end]
end

end # module PFFTDiagnostics
