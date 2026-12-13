module CompatibleIRISGeometry

export data_folds

"""Assign the native three folds without repeated carrier-list searches.

The first occurrence determines the tone number, exactly as native findfirst;
pilots are then excluded, including pilots also present in coded_idx. Zero is
the unseen sentinel until that final exclusion pass. Array access remains
checked because this helper also receives malformed layouts in guard tests.
"""
function data_folds(layout, n::Integer; folds::Integer=3)
    folds >= 2 || throw(ArgumentError("at least two soft-information folds are required"))
    data_fold = zeros(Int, n)
    for (tone, k) in enumerate(layout.coded_idx)
        iszero(data_fold[k]) || continue
        data_fold[k] = mod(tone - 1, Int(folds)) + 1
    end
    for k in layout.pilot_idx
        # Native membership testing ignores pilot positions not in coded_idx.
        1 <= k <= n && (data_fold[k] = 0)
    end
    data_fold
end

end
