isdefined(@__MODULE__, :CompatibleIRIS) || include("iris_speed_adapter.jl")

module CompatibleIRISAdapter

using SHA
using ..CompatibleIRIS

export available_variants, prepare_variant!, decode_variant, native_modulation

const VARIANTS = (:iris_bp, :ofdm_bp_feedback_ici)
available_variants() = VARIANTS

"""Copy native modem configuration while excluding cached code, layout and messages.

IRIS uses the Standard-OFDM front end with its registered eight-iteration BP
calls. The existing receiver supplies the waveform, code geometry, pilots and
framing; it does not supply decoder state to the native IRIS receiver.
"""
function native_modulation(runtime::Module, source)
    dynamic = (:code, :layout, :bp_scratch, :receiver_trace)
    modulation = Base.invokelatest(getfield, runtime, :Modulation)
    fields = fieldnames(modulation)
    config = (; (name => getproperty(source, name) for name in fields
                  if !(name in dynamic) && hasproperty(source, name))...)
    Base.invokelatest(modulation;
        merge(config, (; mode=:standard, sync=false, bp_iterations=8))...)
end

function validate_geometry(runtime, modem, context)
    code = Base.invokelatest(Base.invokelatest(getfield, runtime, :_code), modem)
    expected = context.plan.code
    for name in fieldnames(typeof(code))
        hasproperty(expected, name) && isequal(getproperty(code, name), getproperty(expected, name)) ||
            error("native IRIS and existing runner code differ at $name")
    end
    layouts = Base.invokelatest(Base.invokelatest(getfield, runtime, :_frame_layouts), modem, context.fs)
    length(layouts) == length(context.plan.layouts) || error("native IRIS frame symbol count differs")
    for (layout, expected_layout) in zip(layouts, context.plan.layouts)
        for name in (:active, :pilot_idx, :pilot_syms, :coded_idx, :bit_indices)
            isequal(getproperty(layout, name), getproperty(expected_layout, name)) ||
                error("native IRIS and existing runner carrier layout differ at $name")
        end
    end
    modulations = Base.invokelatest(getfield, runtime, :Modulations)
    capacity = Base.invokelatest(modulations.bitspersymbol, modem)
    capacity == context.payload_length || error("native IRIS payload/CRC capacity differs")
    (; code, layouts)
end

function prepare_variant!(variant_id, context; optimized::Bool=true)
    id = Symbol(variant_id)
    id in VARIANTS || throw(ArgumentError("unknown IRIS variant: $id"))
    states = get!(() -> IdDict{Any,Any}(), context.cache, :iris_adapter_states)
    get!(states, context.plan) do
        runtime = CompatibleIRIS.load_runtime(context.core)
        source = hasproperty(context, :original_receiver) ? context.original_receiver : context.receiver
        modem = native_modulation(runtime, source)
        geometry = validate_geometry(runtime, modem, context)
        parameters = Base.invokelatest(Base.invokelatest(getfield, runtime, :_ofdm_bp_feedback_ici_parameters))
        helper_sha256 = Dict(name => bytes2hex(sha256(read(joinpath(@__DIR__, name))))
            for name in ("iris_adapter.jl", "iris_speed_adapter.jl", "iris_speed_kernels.jl", "iris_speed_geometry.jl"))
        source_pin_inventory = (; helper_sha256,
            native_sha256=Dict(CompatibleIRIS.SOURCE_HASHES))
        (; runtime, modem, code=geometry.code, layouts=geometry.layouts, parameters, call_lock=ReentrantLock(),
           source_sha256=last(CompatibleIRIS.SOURCE_HASHES).second, source_pin_inventory)
    end
end

function _decode(prepared, context, optimized)
    lock(prepared.call_lock)
    try
        CompatibleIRIS.decode_waveform(prepared.runtime, prepared.modem, context.waveform;
            fs=context.fs, payload_nbits=context.payload_length,
            parameters=prepared.parameters, optimized)
    finally
        unlock(prepared.call_lock)
    end
end

"""Decode through the existing corrected-waveform runner; native reference remains selectable."""
function decode_variant(variant_id, context; optimized::Bool=true)
    prepared = prepare_variant!(variant_id, context; optimized)
    measured = @timed _decode(prepared, context, optimized)
    raw = measured.value
    word = BitVector(raw.selected_lpost_metric .> 0)
    payload = context.payload_from_word(word)
    selected = only(record for record in raw.rounds if record.round == raw.selected_round)
    numerical_valid = all(isfinite, raw.selected_lpost_metric) &&
        all(record -> all(isfinite, record.metrics), raw.rounds)
    config = (; variant=Symbol(variant_id), optimized,
        optimization=optimized ? "linear fold construction; typed per-symbol kernels; reusable initial/fit buffers and fixed-soft curvature; final loss-only evaluation" :
            "native IRIS reference",
        iteration_policy="native eight BP iterations per call; at most four calls and three feedback updates",
        boundary="corrected waveform through native OFDM front end, ICI feedback and BP; immutable code/layout preparation excluded",
        bp="native cold-start and continuation unchanged",
        source_pin_inventory=prepared.source_pin_inventory)
    (; word, payload, syndrome=selected.syndrome, known_bits_valid=selected.fixed,
       numerical_status=numerical_valid ? :finite : :nonfinite, numerical_valid,
       iterations_run=raw.decoder_iterations, raw_result=raw, solve_seconds=nothing,
       decode_seconds=measured.time, allocated_bytes=measured.bytes, gc_seconds=measured.gctime,
       source_sha256=prepared.source_sha256, effective_config=config)
end

end
