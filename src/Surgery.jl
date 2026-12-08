"""
    Cut

A record of the dependency vectors a cut replaced. Pass it to `restore!` to undo the cut.
"""
const Cut = Vector{Pair{AbstractCausalVariable, Vector{AbstractCausalVariable}}}

_nodes(x::AbstractCausalVariable) = (x,)
_nodes(xs::Tuple) = xs

function _swap!(cut::Cut, node::AbstractCausalVariable, dependencies::Vector{AbstractCausalVariable})
    push!(cut, node => children(node))
    setchildren!(node, dependencies)
    return cut
end

"""
    restore!(cut::Cut)

Undoes a `cutincoming!` or `cutoutgoing!`, putting back every dependency vector it replaced.
"""
function restore!(cut::Cut)
    for (node, dependencies) in Iterators.reverse(cut)
        setchildren!(node, dependencies)
    end
    return empty!(cut)
end

"""
    cutincoming!(x::CausalVariable...)

Removes the arrows into each `x` (the graph ``G_{\\overline{X}}``), in place, and returns a `Cut` to `restore!`.

Each `x` keeps its mechanism, but its inputs now come from an imposter: an independent `replicate` of `x`'s
ancestry. Sampling the cut graph draws `x` from its marginal, independently of its canonical ancestors,
which is the stochastic intervention ``do(X \\sim P(X))``. To fix `x` to a value instead, use `setvalue!`
inside `simulate`.

Cached values are not touched; `refresh!` (or `simulate`) before sampling. Cutting mutates shared
structure, so do not cut while a `Population` is being resolved.
"""
function cutincoming!(xs::NTuple{N,AbstractCausalVariable}) where N
    cut = Cut()
    for x in xs
        _swap!(cut, x, collect(AbstractCausalVariable, children(replicate(x))))
    end
    return cut
end
cutincoming!(xs::AbstractCausalVariable...) = cutincoming!(xs)

"""
    cutoutgoing!(root, x::CausalVariable...)

Removes the arrows out of each `x` (the graph ``G_{\\underline{X}}``) within the dependencies of `root`, in place,
and returns a `Cut` to `restore!`. `root` may be a variable or a tuple of variables.

The effects of `x` now read an imposter: an independent `replicate` of `x`. The canonical `x` keeps its own causes,
so it can still be resolved, conditioned on and separated as before.

Cached values are not touched; `refresh!` (or `simulate`) before sampling. Cutting mutates shared
structure, so do not cut while a `Population` is being resolved.
"""
function cutoutgoing!(root, xs::NTuple{N,AbstractCausalVariable}) where N
    cut = Cut()
    imposters = IdDict{AbstractCausalVariable, AbstractCausalVariable}(x => replicate(x) for x in xs)
    for node in collect(preorder(_nodes(root)...))
        any(d -> haskey(imposters, d), children(node)) || continue
        _swap!(cut, node, AbstractCausalVariable[get(imposters, d, d) for d in children(node)])
    end
    return cut
end
cutoutgoing!(root, xs::AbstractCausalVariable...) = cutoutgoing!(root, xs)

"""
    cutincoming(f, x::CausalVariable...)

Runs `f()` with the arrows into each `x` removed (see `cutincoming!`), then restores the graph.

```julia
cutincoming(x) do
    simulate(1000, y)
end
```
"""
function cutincoming(f, xs::AbstractCausalVariable...)
    cut = cutincoming!(xs)
    try
        return f()
    finally
        restore!(cut)
    end
end

"""
    cutoutgoing(f, root, x::CausalVariable...)

Runs `f()` with the arrows out of each `x` removed within `root` (see `cutoutgoing!`), then restores the graph.

```julia
cutoutgoing(y, x) do
    isdseparated(x, y)
end
```
"""
function cutoutgoing(f, root, xs::AbstractCausalVariable...)
    cut = cutoutgoing!(root, xs)
    try
        return f()
    finally
        restore!(cut)
    end
end
