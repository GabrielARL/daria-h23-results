using Serialization, Printf
root = "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/execution-001"
cases = [("anchor", "p05-snr30-red1-h1-f23"), ("screen5", "p025-snr12-red1-h1-f42"),
         ("screen5", "p025-snr16-red2-h1-f10"), ("screen5", "p05-snr08-red3-h1-f04"),
         ("screen5", "p05-snr06-red4-h1-f23"), ("screen5", "p15-snr02-red4-h1-f25")]
for (profile, id) in cases
    t = open(deserialize, joinpath(root, profile, "cases", id, "repeat-1", "trace.bin"))
    e = t.temporal_noise_estimate
    exact = t.exact_replay_noise_power
    N = 1024
    zero_precision = [1 / max(r.raw, r.floor) for r in t.temporal_prior_records]
    exact_pn = N * exact ./ e.scales .^ 2
    exact_precision = [1 / max(r.raw - (exact_pn[i + 1] + abs2(r.gain) * exact_pn[i]), r.floor)
                       for (i, r) in enumerate(t.temporal_prior_records)]
    e1 = sum(x[1] for x in e.bin_energies); g1 = sum(x[1] for x in e.row_gains)
    @printf("%-24s n_hat=%.5f exact=%.5f R=%.3f | bin1 per-gain=%.5f others=%.5f | cfo=%+.2f updates=%d syndrome=%d\n",
        id, e.noise_input_estimate, exact, e.noise_input_estimate / exact,
        e1 / g1, (e.numerator - e1) / (e.total_gain - g1), e.residual_offset,
        t.registered_updates_completed, t.independently_recomputed_syndrome)
    @printf("    precision zero=%s\n              est =%s\n              exact=%s floors(est)=%s\n",
        string(round.(zero_precision; digits=3)), string(round.(t.temporal_prior_precision; digits=3)),
        string(round.(exact_precision; digits=3)), string([r.floor_active for r in t.temporal_prior_records]))
    nested = all(u -> u.completed && u.bit_nested_certificate_passed && u.channel_nested_certificate_passed, t.updates)
    println("    all 50 nested certificates passed: ", nested && length(t.updates) == 50,
        "; prior derivations: ", t.temporal_prior_derivations, "; noise metadata used: ", t.temporal_noise_metadata_used,
        "; decoder calls: ", t.decoder_calls + t.bp_calls + t.minsum_calls)
end
