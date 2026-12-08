using Distributions: Chisq, ccdf
import Distributions: entropy

"""
    entropy(distr::EmpiricalDistribution)

The Shannon entropy, in nats, of an empirical distribution.
"""
entropy(distr::EmpiricalDistribution) = -sum(p -> p * log(p), probs(distr))

_entropy(columns::AbstractVector...) = isempty(columns) ? 0.0 : entropy(distribution(columns...))

"""
    mutualinformation(x::AbstractVector, y::AbstractVector, z::AbstractVector...)

The plug-in estimate, in nats, of the mutual information between discrete samples `x` and `y`,
conditional on the samples `z` when given. Zero means independent (given `z`) in the sample.

```julia
xs, ys = simulate(10_000, x, y)
mutualinformation(xs, ys)
```
"""
mutualinformation(x::AbstractVector, y::AbstractVector, z::AbstractVector...) =
    _entropy(x, z...) + _entropy(y, z...) - _entropy(x, y, z...) - _entropy(z...)

"""
    implications(observed::NamedTuple)

Lists conditional independencies that the DAG implies between the `observed` variables, which data can test.
For each pair, the observed parents of one or the other are tried as the conditioning set.

Returns a vector of `(a, b, given)` named tuples of variable names, meaning `a` is independent of `b` given `given`.
"""
function implications(observed::NamedTuple)
    g = LatentProjection(observed)
    found = @NamedTuple{a::Symbol, b::Symbol, given::Vector{Symbol}}[]
    for i in eachindex(g.nodes), j in i+1:length(g.nodes)
        for parents in (g.parents[i], g.parents[j])
            given = setdiff(parents, (i, j))
            if isdseparated(g.nodes[i], g.nodes[j], Tuple(g.nodes[k] for k in given))
                push!(found, (a = g.names[i], b = g.names[j], given = _names(g, given)))
                break
            end
        end
    end
    return found
end

"""
    consistency(observed::NamedTuple, data::NamedTuple)

Tests each of the DAG's `implications` against discrete `data`, which holds a column per observed variable
(e.g. `(; x = xs, y = ys)`).

Returns, for each implication, its conditional mutual information in the data and the p-value of a G-test
(``2N \\cdot I`` is ``\\chi^2`` under independence). A small p-value means the data contradicts the DAG.
"""
function consistency(observed::NamedTuple, data::NamedTuple)
    n = length(first(data))
    return map(implications(observed)) do (a, b, given)
        conditions = [data[v] for v in given]
        information = mutualinformation(data[a], data[b], conditions...)
        strata = isempty(conditions) ? 1 : length(unique(zip(conditions...)))
        df = (length(unique(data[a])) - 1) * (length(unique(data[b])) - 1) * strata
        pvalue = df > 0 ? ccdf(Chisq(df), 2n * information) : 1.0
        (; a, b, given, information, pvalue)
    end
end
