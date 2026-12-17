module CompatibleN2048Fixtures
function payload_from_word(core, plan, word)
    length(word) == plan.code.n || throw(DimensionMismatch("decoder word length differs"))
    metrics = ifelse.(word, 1.0, -1.0)
    values = Vector{Float64}(undef, plan.payload_length)
    endpoint = Base.invokelatest(core._write_payload_metrics!, values, 1, plan.modem, plan.code, metrics, plan.payload_length)
    endpoint == plan.payload_length + 1 || error("decoder payload is incomplete")
    BitVector(values .> 0)
end

function decoder_context(fixture; cache=Dict{Symbol,Any}(), iterations=50,
                         repo_root=get(ENV, "DARIA_REPO_ROOT", REPOSITORY_ROOT))
    fixture.rate == "1/4" || error("R14 worker requires rate 1/4")
    rt = fixture.runtime; core = rt.core; plan = fixture.context.plan; waveform = fixture.case.waveform
    received = Base.invokelatest(core._require_finite_waveform, Base.invokelatest(core._complex_waveform, waveform))
    observations = Base.invokelatest(core._frame_observations, plan.modem, received, length(plan.layouts))
    candidates = Base.invokelatest(core._joint_cz_acquisition_candidates, plan.modem, plan.layouts, observations)
    isempty(candidates) && error("residual CFO acquisition returned no candidate")
    selected = argmin([(x.pilot_score, abs(x.cfo), x.cfo) for x in candidates])
    problem = Base.invokelatest(core._joint_cz_materialize_candidate, plan.modem, plan.code, plan.layouts,
        observations, core._joint_cz_problem, candidates[selected])
    Base.invokelatest(core._joint_cz_release_unretained_spectra!, candidates, [selected])
    seed = Base.invokelatest(core._joint_cz_initial_state, problem, zeros(problem.nbits))
    raw_llr = Base.invokelatest(core._joint_cz_channel_llrs, problem, seed)
    all(isfinite, raw_llr) || error("nonfinite canonical LLRs")
    initial_b = Float64.(raw_llr .< 0); llr = clamp.(raw_llr, -20.0, 20.0)
    initial_b[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    problem.nbits == 12240 && plan.code.k == 3060 || error("R14 LDPC geometry changed")
    accept_word = word -> Bool(Base.invokelatest(core._frame_crc_valid_from_metrics, plan.modem, plan.code,
        ifelse.(word, 1.0, -1.0), plan.payload_length))
    extract = word -> payload_from_word(core, plan, word)
    diagnostics = fixture.case.diagnostics; geometry = fixture.context.geometry
    diagnostics.acquired || error("front-end acquisition failed")
    diagnostics.payload_samples == geometry.payload_samples || error("front-end payload geometry changed")
    frontend = (; input_samples=Int(diagnostics.input_samples), payload_start=Int(geometry.payload_start),
        payload_samples=Int(geometry.payload_samples), fs=Float64(geometry.fs), timing_samples=Float64(diagnostics.timing_samples),
        time_scale=Float64(diagnostics.time_scale), frequency_offset_hz=Float64(diagnostics.frequency_offset_hz))
    (; cajode=rt.cajode, core, modules=rt.modules, plan, receiver=plan.modem, code=plan.code,
       original_receiver=fixture.context.receivers.jade, waveform, noise_power=fixture.case.noise_power,
       problem, initial_b, channel_llr=llr, llr, raw_channel_llr=raw_llr, terminal_llr_clip=20.0,
       check_vars=problem.code.check_vars, fixed=problem.fixed, fixedmask=problem.fixed,
       fixed_bits=problem.fixed_bits, fixedbits=problem.fixed_bits, accept_word,
       payload_from_word=extract, payload_length=plan.payload_length, fc=plan.fc, fs=plan.fs,
       iterations, frontend, repo_root, cache, case_id=fixture.case.case_id,
       configuration_id=fixture.context.configuration, snr_db=Float64(fixture.identity["snr_db"]))
end
end
