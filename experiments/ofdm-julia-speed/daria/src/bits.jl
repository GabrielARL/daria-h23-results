# Retain the native first update. A second update discovers the static CSC
# connectivity once, then later updates refill numeric values and compact exact
# zeros without re-sorting triplets. All products, sums and traversal orders are
# the same as SPEED-S2; its Jacobi update and Gershgorin scan remain untouched.
function S2.bit_workspace!(cache::S2.BitWorkspaceCache, problem::WorkspaceProblem,
                          state::JC.State, w::AbstractVector{<:Real};
                          config::JR.RobustConfig)
    if cache.refills == 0
        return invoke(S2.bit_workspace!,
            Tuple{S2.BitWorkspaceCache,Any,JC.State,AbstractVector{<:Real}},
            cache, problem, state, w; config)
    end
    pattern = problem.bit_pattern[]
    if pattern === nothing
        pattern = BitPatternCache(cache.matrix_rows, cache.matrix_columns,
            cache.matrix_values, problem.nbits)
        problem.bit_pattern[] = pattern
    end
    _refill_bit_workspace!(pattern, cache, problem, state, w; config)
end

function _refill_bit_workspace!(pattern::BitPatternCache,
                                cache::S2.BitWorkspaceCache, problem::WorkspaceProblem,
                                state::JC.State, w::AbstractVector{<:Real};
                                config::JR.RobustConfig)
    S2._validate_bit_cache(cache, problem, w)
    N = size(problem.y, 1)
    symbol_count = size(problem.y, 2)
    length(w) == N * symbol_count || throw(DimensionMismatch(
        "weights differ from the observations"))
    fill!(cache.residual, 0.0 + 0.0im)
    fill!(cache.row_weight, 0.0)
    fill!(cache.variance_concavity, 0.0)
    fill!(cache.gradient_x, 0.0)
    for row in eachindex(cache.row_bits)
        empty!(cache.row_bits[row])
        empty!(cache.row_coefficients[row])
    end

    root_two = sqrt(2.0)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = RC._joint_cz_symbols!(
            cache.symbols[symbol], local_problem, state.x)
        scale = 1.0 / problem.variances[symbol]
        @inbounds for carrier in local_problem.active
            row = JC._row_index(N, symbol, carrier)
            weight = scale * w[row]
            prediction = zero(ComplexF64)
            bits = cache.row_bits[row]
            coefficients = cache.row_coefficients[row]
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                response = state.C[response_slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                tone = local_problem.symbol_slots[neighbor]
                tone == 0 && continue
                i_bit = local_problem.bit_indices[1, tone]
                j_bit = local_problem.bit_indices[2, tone]
                if !problem.fixed[i_bit]
                    push!(bits, i_bit)
                    push!(coefficients, response / root_two)
                    cache.variance_concavity[i_bit] += 2.0 * weight *
                        config.jc.expected_variance_weight * abs2(response)
                end
                if j_bit > 0 && !problem.fixed[j_bit]
                    push!(bits, j_bit)
                    push!(coefficients, im * response / root_two)
                    cache.variance_concavity[j_bit] += 2.0 * weight *
                        config.jc.expected_variance_weight * abs2(response)
                end
            end
            cache.residual[row] = prediction - problem.y[carrier, symbol]
            cache.row_weight[row] = weight
        end
    end

    triplet = 0
    for row in eachindex(cache.row_bits)
        bits = cache.row_bits[row]
        coefficients = cache.row_coefficients[row]
        S2._combine_bits_noalloc!(bits, coefficients)
        weight = cache.row_weight[row]
        @inbounds for left_position in eachindex(bits)
            left_bit = bits[left_position]
            left_coefficient = coefficients[left_position]
            cache.gradient_x[left_bit] += 2.0 * weight *
                real(conj(left_coefficient) * cache.residual[row])
            for right_position in eachindex(bits)
                triplet += 1
                cache.matrix_values[triplet] = 2.0 * weight * real(
                    conj(left_coefficient) * coefficients[right_position])
            end
        end
    end
    @inbounds for bit in eachindex(cache.variance_concavity)
        problem.fixed[bit] && continue
        triplet += 1
        cache.matrix_values[triplet] = -0.5 * cache.variance_concavity[bit]
        cache.gradient_x[bit] -=
            0.5 * cache.variance_concavity[bit] * state.x[bit]
    end
    triplet == length(cache.matrix_values) || error(
        "the cached bit-quadratic triplet structure changed")
    K = _compact_bit_quadratic!(pattern, cache.matrix_values)
    mul!(cache.Kx, K, state.x)
    @inbounds for bit in eachindex(cache.q)
        cache.q[bit] = cache.gradient_x[bit] - cache.Kx[bit]
    end
    cache.refills += 1
    JC.BitWorkspace(K, cache.q, cache.Kx, cache.variance_concavity)
end
