# Native IRIS validation from the frozen campaign; only codeword length changes to12240.
function validate_raw(raw)
    finite_tree(raw) || error("Nonfinite native state/trace")
    parameter_record(raw.parameters)==PARAMETER_VALUES || error("Native IRIS parameters changed")
    raw.likelihood===:legacy || error("IRIS likelihood differs from archived baseline")
    rounds=raw.rounds
    1<=length(rounds)<=4 && raw.decoder_calls==length(rounds) || error("IRIS decoder call budget changed")
    [r.round for r in rounds]==collect(0:length(rounds)-1) || error("IRIS round schedule changed")
    all(r->0<=r.iterations<=8,rounds) || error("Native per-call iteration ceiling changed")
    raw.decoder_iterations==sum(r.iterations for r in rounds) <=32 || error("Native total iteration budget changed")
    raw.decoder_iteration_budget==8raw.decoder_calls || error("Native budget record changed")
    all(r->r.strict==(r.valid && r.fixed && r.crc===true),rounds) || error("Native acceptance record inconsistent")
    all(r->!r.strict,rounds[1:end-1]) || error("IRIS continued after native strict acceptance")
    length(rounds)==4 || last(rounds).strict || error("IRIS stopped without native acceptance")
    selected=only(r for r in rounds if r.round==raw.selected_round)
    first_strict=findfirst(r->r.strict,rounds)
    expected_index=first_strict===nothing ? argmin([r.syndrome for r in rounds]) : first_strict
    selected.round==rounds[expected_index].round || error("Native first-strict/minimum-syndrome selection changed")
    expected_reason=selected.strict ?
        (selected.round==0 ? :round0_strict : :strict_acceptance) :
        (selected.round==0 ? :round0_minimum_syndrome : :minimum_syndrome_weight)
    raw.selected_reason===raw.guarded_reason===expected_reason &&
        raw.guarded_round==selected.round || error("Native selection reason/guard changed")
    isequal(selected.lpost_metric,raw.selected_lpost_metric) &&
        isequal(selected.metrics,raw.selected_metrics) || error("Native selected arrays differ")
    for (actual,expected) in ((raw.guarded_lpost_metric,selected.lpost_metric),
        (raw.guarded_metrics,selected.metrics),(raw.raw_lpost_metric,last(rounds).lpost_metric),
        (raw.raw_metrics,last(rounds).metrics),(raw.round0_lpost_metric,first(rounds).lpost_metric),
        (raw.round0_metrics,first(rounds).metrics))
        isequal(actual,expected) || error("Native round/guard array alias differs")
    end
    all(r->length(r.metrics)==length(r.lpost_metric)==length(r.applied)==
        length(r.posterior)==length(r.extrinsic)==12240,rounds) || error("Native codeword trace geometry changed")
    # CRC, syndrome and known-bit failures are measured outcomes, not numerical failures.
    true
end
