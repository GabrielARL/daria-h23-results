using Test

# Reuse the complete inactive-noise/frequency/temporal suite with exactly one
# scientific change: the robust scale becomes Inf.  The adapter profile omits
# delta, as the production wrapper does, so the source default selects this
# quadratic path.
const PNE_PARENT_TEST = normpath(joinpath(
    @__DIR__, "..", "inactive_noise_pilot_temporal",
    "test_inactive_noise_pilot_temporal.jl"))
let source = read(PNE_PARENT_TEST, String)
    source = replace(source,
        "const INZ_DELTA = 0.926" => "const INZ_DELTA = Inf")
    source = replace(source,
        ":rho => 3.0, :temporal_weight => 1.0, :delta => INZ_DELTA,\n" =>
        ":rho => 3.0, :temporal_weight => 1.0,\n")
    include_string(Main, source, PNE_PARENT_TEST)
end

@testset "plain normalized expected squared-error configuration" begin
    fixture = inz_fixture(noise_variance=0.05)
    problem = fixture.problem
    config = inz_config()
    initialized = inz_initial(problem)
    state, plan = initialized.state, initialized.plan
    workspace = LS.prepare_workspace(problem; frontend=fixture.frontend)

    @test config.lambda == 4.0
    @test config.beta == 0.8
    @test config.expected_variance_weight == 1.0
    @test config.rho == 3.0
    @test config.temporal_weight == 1.0
    @test isinf(config.delta)
    @test config.frequency_weight == 0.2
    @test config.noise_subtraction == 1.0

    manual = rp_manual_energies(problem, state.C, state.x, config)
    evaluated = LS.objective(problem, state, plan;
        config, augmented=false, workspace)
    manual_first_term = sum(manual.energies[manual.active])
    @test evaluated.terms.physical + evaluated.terms.expected_variance ≈
        manual_first_term rtol=8eps(Float64)
    @test evaluated.terms.quadratic_fit ≈ manual_first_term rtol=8eps(Float64)
    @test evaluated.terms.robust_fit ≈ manual_first_term rtol=8eps(Float64)

    weight_record = LS.refresh_observation_weights!(
        workspace, problem, state, config; phase=:plain_error_test)
    @test weight_record.weight_min == 1.0
    @test weight_record.weight_mean == 1.0
    @test all(isone, workspace.temporal_observation_weights)

    result = LS.solve(problem, copy(state.C), copy(state.b);
        plan, config, iterations=3, bit_kkt_tolerance=0.0,
        bit_max_sweeps=17, channel_kkt_tolerance=1e-10,
        early_stop_on_accepted=false, frontend=fixture.frontend)
    @test result.numerical_status == :passed
    @test result.trace.data_fit == :quadratic_expected_observation_energy
    @test result.trace.pseudo_huber_active == false
    @test result.trace.temporal_observation_weights == :unit
    @test result.trace.conditional_channel_minimization
    @test all(update -> update.completed && update.channel_ran &&
        update.bit_nested_certificate_passed &&
        update.channel_nested_certificate_passed, result.trace.updates)
end

