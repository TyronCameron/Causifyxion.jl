import Distributions: estimate

"""
    LatentProjection

The DAG as seen through a set of named, observed variables. Every other variable is latent.
An observed variable's parents are the observed variables reached from it through latent variables only.
Two observed variables are confounded (a bidirected edge) when they share a latent ancestor reached that way.
"""
struct LatentProjection
    names::Vector{Symbol}
    nodes::Vector{AbstractCausalVariable}
    parents::Vector{BitSet}
    confounded::Vector{BitSet}
    order::Vector{Int}
end

function LatentProjection(observed::NamedTuple)
    names = collect(Symbol, keys(observed))
    nodes = collect(AbstractCausalVariable, values(observed))
    index = IdDict{AbstractCausalVariable, Int}(node => i for (i, node) in enumerate(nodes))
    parents = [BitSet() for _ in nodes]
    latents = [Base.IdSet{AbstractCausalVariable}() for _ in nodes]
    for (i, node) in enumerate(nodes)
        walk = preorder(node; connector = (effect, _) -> effect === node || !haskey(index, effect))
        for ancestor in Iterators.drop(walk, 1)
            haskey(index, ancestor) ? push!(parents[i], index[ancestor]) : push!(latents[i], ancestor)
        end
    end
    confounded = [BitSet(j for j in eachindex(nodes) if j != i && any(in(latents[j]), latents[i])) for i in eachindex(nodes)]
    return LatentProjection(names, nodes, parents, confounded, _toposort(parents))
end

function _toposort(parents)
    order = Int[]
    placed = falses(length(parents))
    function place(i)
        placed[i] && return
        placed[i] = true
        foreach(place, parents[i])
        push!(order, i)
    end
    foreach(place, eachindex(parents))
    return order
end

_indices(g::LatentProjection, x) = BitSet(_index(g, node) for node in _nodes(x))
function _index(g::LatentProjection, node::AbstractCausalVariable)
    i = findfirst(n -> n === node, g.nodes)
    i === nothing && throw(ArgumentError("$node is not one of the observed variables $(g.names)"))
    return i
end
_names(g::LatentProjection, set) = [g.names[i] for i in g.order if i in set]

function _ancestors(g::LatentProjection, of::BitSet, within::BitSet; cut = BitSet())
    found = BitSet()
    frontier = collect(of)
    while !isempty(frontier)
        i = pop!(frontier)
        i in found && continue
        push!(found, i)
        i in cut && continue
        append!(frontier, intersect(g.parents[i], within))
    end
    return found
end

function _components(g::LatentProjection, within::BitSet)
    components = BitSet[]
    remaining = copy(within)
    while !isempty(remaining)
        component = BitSet()
        frontier = [first(remaining)]
        while !isempty(frontier)
            i = pop!(frontier)
            i in component && continue
            push!(component, i)
            append!(frontier, intersect(g.confounded[i], within))
        end
        setdiff!(remaining, component)
        push!(components, component)
    end
    return components
end

#─────────────────────────────────────────────────────────────────────────────#
# Formulas
#─────────────────────────────────────────────────────────────────────────────#

"""
    Formula

A symbolic expression for a causal quantity in terms of distributions that data can estimate.
Returned by `identify` and `transport`; evaluate it with `estimate`.
"""
abstract type Formula end

"""
    Probability(variables, given, actions, target)

``P(variables \\mid do(actions), given)``. `target` marks a distribution of the target domain, shown as ``P^*``.
"""
struct Probability <: Formula
    variables::Vector{Symbol}
    given::Vector{Symbol}
    actions::Vector{Symbol}
    target::Bool
end

"""
    Marginal(over, body)

``\\sum_{over} body``.
"""
struct Marginal <: Formula
    over::Vector{Symbol}
    body::Formula
end

"""
    Product(factors)

The product of `factors`.
"""
struct Product <: Formula
    factors::Vector{Formula}
end

"""
    Quotient(numerator, denominator)

`numerator / denominator`.
"""
struct Quotient <: Formula
    numerator::Formula
    denominator::Formula
end

_marginal(over, body) = isempty(over) ? body : Marginal(over, body)
_product(factors) = length(factors) == 1 ? only(factors) : Product(factors)

function Base.show(io::IO, p::Probability)
    conditions = String[]
    isempty(p.actions) || push!(conditions, "do($(join(p.actions, ", ")))")
    append!(conditions, string.(p.given))
    print(io, p.target ? "P*(" : "P(", join(p.variables, ", "))
    isempty(conditions) || print(io, " | ", join(conditions, ", "))
    print(io, ")")
end
Base.show(io::IO, m::Marginal) = print(io, "Σ_{", join(m.over, ", "), "} ", m.body)
Base.show(io::IO, p::Product) = join(io, (f isa Probability ? f : "[$f]" for f in p.factors), " ")
Base.show(io::IO, q::Quotient) = print(io, "[", q.numerator, "] / [", q.denominator, "]")

#─────────────────────────────────────────────────────────────────────────────#
# Identification
#─────────────────────────────────────────────────────────────────────────────#

"""
    NotIdentifiableError

The causal effect cannot be computed from the available distributions. `forest` and `subforest` name the
variables of the hedge that witnesses this.
"""
struct NotIdentifiableError <: Exception
    forest::Vector{Symbol}
    subforest::Vector{Symbol}
end
Base.showerror(io::IO, e::NotIdentifiableError) =
    print(io, "Not identifiable: hedge formed by {", join(e.forest, ", "), "} and {", join(e.subforest, ", "), "}")

struct Joint
    formula::Union{Nothing, Formula}
    domain::BitSet
    base::Probability
end

function _marginal(g::LatentProjection, P::Joint, keep::BitSet)
    P.formula === nothing && return Probability(_names(g, keep), Symbol[], P.base.actions, P.base.target)
    return _marginal(_names(g, setdiff(P.domain, keep)), P.formula)
end

function _conditional(g::LatentProjection, P::Joint, i::Int)
    given = BitSet(j for j in g.order[1:findfirst(==(i), g.order) - 1] if j in P.domain)
    P.formula === nothing && return Probability([g.names[i]], _names(g, given), P.base.actions, P.base.target)
    joint = _marginal(g, P, union(given, i))
    return isempty(given) ? joint : Quotient(joint, _marginal(g, P, given))
end

_restrict(g::LatentProjection, P::Joint, keep::BitSet) =
    Joint(P.formula === nothing ? nothing : _marginal(g, P, keep), keep, P.base)

function _id(g::LatentProjection, y::BitSet, x::BitSet, P::Joint)
    V = P.domain
    isempty(x) && return _marginal(g, P, y)
    ancestral = _ancestors(g, y, V)
    ancestral == V || return _id(g, y, intersect(x, ancestral), _restrict(g, P, ancestral))
    unaffected = setdiff(V, x, _ancestors(g, y, V; cut = x))
    isempty(unaffected) || return _id(g, y, union(x, unaffected), P)
    components = _components(g, setdiff(V, x))
    if length(components) > 1
        factors = Formula[_id(g, s, setdiff(V, s), P) for s in components]
        return _marginal(_names(g, setdiff(V, y, x)), _product(factors))
    end
    s = only(components)
    whole = _components(g, V)
    length(whole) == 1 && throw(NotIdentifiableError(_names(g, V), _names(g, s)))
    if s in whole
        factors = Formula[_conditional(g, P, i) for i in g.order if i in s]
        return _marginal(_names(g, setdiff(s, y)), _product(factors))
    end
    larger = only(c for c in whole if issubset(s, c))
    factors = Formula[_conditional(g, P, i) for i in g.order if i in larger]
    return _id(g, y, intersect(x, larger), Joint(_product(factors), larger, P.base))
end

"""
    identify(y, x, observed::NamedTuple)

Finds a formula for ``P(y \\mid do(x))`` in terms of the observational distribution of the `observed` variables,
using the ID algorithm of Shpitser & Pearl (2006). Throws a `NotIdentifiableError` if there is none.

`observed` names the variables that data is available for, e.g. `(; x, m, y)`. Every other variable in the DAG
is latent. `y` and `x` are observed variables, or tuples of them.

Example (the front-door criterion):

```julia
u = causify(Bernoulli(0.5))
x = @causify rand() < (u ? 0.8 : 0.2)
m = @causify rand() < (x ? 0.9 : 0.1)
y = @causify rand() < (m ? (u ? 0.9 : 0.5) : (u ? 0.4 : 0.1))

identify(y, x, (; x, m, y)) # Σ_{m} P(m | x) [Σ_{x} P(x) P(y | x, m)]
```
"""
function identify(y, x, observed::NamedTuple)
    g = LatentProjection(observed)
    P = Joint(nothing, BitSet(eachindex(g.nodes)), Probability(Symbol[], Symbol[], Symbol[], false))
    return _id(g, _indices(g, y), _indices(g, x), P)
end

"""
    transport(y, x, observed::NamedTuple, differs)

Finds a formula for the target domain's ``P^*(y \\mid do(x))``, from observational data in the target (``P^*``)
and experimental data in a source domain where `x` was intervened on (``P(\\cdot \\mid do(x))``).
Throws a `NotIdentifiableError` if it finds none.

The DAG is shared by both domains. `differs` are the variables whose mechanisms differ between them
(each has a selection node pointing into it); a variable or a tuple of variables.

The effect is split into the c-factors of the ancestors of `y` once `x` is removed. Each c-factor is identified
from the target's observations if possible, otherwise from the source's experiment, which is only allowed
when no member of the c-factor differs between domains. This is sound, but not complete.
"""
function transport(y, x, observed::NamedTuple, differs)
    g = LatentProjection(observed)
    V = BitSet(eachindex(g.nodes))
    xs = _indices(g, x)
    changed = _indices(g, differs)
    target = Joint(nothing, V, Probability(Symbol[], Symbol[], Symbol[], true))
    source = Joint(nothing, setdiff(V, xs), Probability(Symbol[], Symbol[], _names(g, xs), false))
    ys = _indices(g, y)
    ancestral = _ancestors(g, ys, setdiff(V, xs))
    factors = map(_components(g, ancestral)) do component
        try
            return _id(g, component, setdiff(V, component), target)
        catch e
            (e isa NotIdentifiableError && isempty(intersect(component, changed))) || rethrow()
            return _id(g, component, setdiff(source.domain, component), source)
        end
    end
    return _marginal(_names(g, setdiff(ancestral, ys)), _product(Formula[factors...]))
end

#─────────────────────────────────────────────────────────────────────────────#
# Estimation
#─────────────────────────────────────────────────────────────────────────────#

struct Counts{D<:NamedTuple}
    data::D
    tallies::Dict{Vector{Symbol}, Tally}
end
Counts(data::NamedTuple) = Counts(data, Dict{Vector{Symbol}, Tally}())

function _count(counts::Counts, variables::Vector{Symbol}, assignment)
    isempty(variables) && return length(first(counts.data))
    t = get!(() -> tally(collect(zip((counts.data[v] for v in variables)...))), counts.tallies, variables)
    return t(Tuple(assignment[v] for v in variables))
end

_free(p::Probability) = union(p.variables, p.given, p.actions)
_free(m::Marginal) = setdiff(_free(m.body), m.over)
_free(p::Product) = union(map(_free, p.factors)...)
_free(q::Quotient) = union(_free(q.numerator), _free(q.denominator))

_ratio(numerator, denominator) = iszero(denominator) ? 0.0 : numerator / denominator

function _evaluate(p::Probability, assignment, observational, experimental)
    counts = isempty(p.actions) ? observational : experimental
    conditions = sort!(vcat(p.given, p.actions))
    return _ratio(_count(counts, sort!(vcat(p.variables, conditions)), assignment), _count(counts, conditions, assignment))
end
_evaluate(p::Product, assignment, counts...) = prod(f -> _evaluate(f, assignment, counts...), p.factors)
_evaluate(q::Quotient, assignment, counts...) = _ratio(_evaluate(q.numerator, assignment, counts...), _evaluate(q.denominator, assignment, counts...))
function _evaluate(m::Marginal, assignment, counts...)
    supports = [unique(vcat((c.data[v] for c in counts if haskey(c.data, v))...)) for v in m.over]
    return sum(Iterators.product(supports...)) do values
        _evaluate(m.body, merge(assignment, Dict(zip(m.over, values))), counts...)
    end
end

"""
    estimate(formula::Formula, data::NamedTuple, values::NamedTuple; source = data)

Evaluates `formula` at `values` (e.g. `(y = true, x = false)`) by plugging in the empirical probabilities of discrete data.
`values` must assign every free variable of the formula. A formula may keep a free variable other than `y` and `x`
(the napkin graph does), in which case any value of it gives the same effect.

`data` holds a column per observed variable, keyed by the names used in `identify` or `transport`,
e.g. `(; x = xs, m = ms, y = ys)`. Experimental terms ``P(\\cdot \\mid do(x))`` of a transported formula are read from `source`,
an experiment where `x` was randomised.
"""
function estimate(formula::Formula, data::NamedTuple, values::NamedTuple; source = data)
    missed = setdiff(_free(formula), keys(values))
    isempty(missed) || throw(ArgumentError("The formula $formula also depends on $(join(missed, ", ")). The effect is the same for every value of these, so pick one and pass it in `values`."))
    return _evaluate(formula, Dict{Symbol, Any}(pairs(values)), Counts(data), Counts(source))
end
