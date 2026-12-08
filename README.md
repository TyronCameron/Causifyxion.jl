
<p align="center">
  <img src="docs/src/assets/causifyxion.png" width="150" />
</p>

# Causifyxion.jl 

[![Development documentation](https://img.shields.io/badge/docs-dev-blue.svg)](https://TyronCameron.github.io/Causifyxion.jl/dev)
[![Test workflow status](https://github.com/TyronCameron/Causifyxion.jl/actions/workflows/test.yml/badge.svg)](https://github.com/TyronCameron/Causifyxion.jl/actions/workflows/test.yml)
[![Coverage](https://codecov.io/gh/TyronCameron/Causifyxion.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/TyronCameron/Causifyxion.jl)
[![Docs workflow Status](https://github.com/TyronCameron/Causifyxion.jl/actions/workflows/doc.yml/badge.svg)](https://github.com/TyronCameron/Causifyxion.jl/actions/workflows/doc.yml)
[![Aqua QA](https://juliatesting.github.io/Aqua.jl/dev/assets/badge.svg)](https://github.com/JuliaTesting/Aqua.jl)

Causifyxion is a library to help create and manage causally-related variables. 

That includes:

- Setting up functions which run when needed but whose results are otherwise cached.
- Tracking dependencies between variables. 
- Setting up random, sampleable variables from a `Distribution`, or any other sampleable method. 

The original intention behind this package was to build a statistical (random) library with a sampling- or variable-first approach. However, the naming in this package has been kept general to facilitate thinking in a broader scope. As such, there is no requirement that any variable needs to come from a sampleable distribution. 

The principle is straightforward: you create a variable (instead of a distribution or function), and you specify the dependencies. At it's simplest we might have:

```julia
using Dates
x = causify() do # `x` is "Yes" in the first half a minute, and "No" otherwise
	Dates.second(now()) < 30 ? "Yes" : "No"
end 

@assert x isa CausalVariable 
@assert eltype(x) <: String
```

Up to this point, `x` is just a container for a mechanism to sample the value. It has no inherent value itself yet. Indeed if we try to look inside the variable:

```julia
getvalue(x) # throws a `ValueUnknownError`
```

Instead we can resolve the value of the variable (if it does not have a value already) by executing the function inside it:

```julia
underlying_value = resolve!(x) # returns either "Yes" or "No"
```

`resolve!` also sets the value of `x`, so that:

```julia
@assert getvalue(x) == underlying_value
```

Calling `resolve!` repeatedly will yield the exact same result, even if 30 seconds passes, because the resolved value is stored. We can restore a fresh state on `x` by using: 

```julia
refresh!(x)
getvalue(x) # throws a `ValueUnknownError`
```

Finally, we can create a Directed Acyclic Graph (DAG) for `CausalVariables`. For example:

```julia
using Distributions
y = causify(Uniform(0,1))

z = causify(x, y) do x, y 
	length(x) * 500 + y 
end 

@assert eltype(z) <: Float64 # type stability preserved

@assert resolve!(z) == length(getvalue(x)) * 500 + getvalue(y)
```

When I call `resolve!(z)`, it will act on the entire dependency tree (i.e. recursively) of `z`. Same thing when I call `refresh!`. 

```julia
refresh!(z) 

xvals, yvals, zvals = simulate(10, x, y, z) # get back a tuple of data you can easily destructure

# or turn your data into a DataFrame
using DataFrames
df = DataFrame(collect(simulate(10, x, y, z)), [:x, :y, :z])
```

Finally, it's possible to invalidate all downstream caches between a parent and an invalid cache item recursively, as follows: 

```julia
resolve!(z) # ensure we have some values
invalidate!(z, x) # invalidate all causal vars between `z` and `x` (taking every possible route to get there). If `z` depends on all of `x`'s upstream consumers, then all upstream consumers will be set unknown. 

@assert isunknown(x)
@assert isunknown(z)
@assert isknown(y)
```

It is crucial that this package mutates the state of Causal Variables, and variables continue to have the same value until they are set as unknown. Used incorrectly, this is can cause spooky action at a distance. Treat the `!` functions as recursive mutations in this package. 


## Example: the Monty Hall problem

In the classic Monty Hall problem, you are presented with 3 doors. Behind one is a car, and behind each of the other two is a goat. 
You pick any door you want (we used door 1 without loss of generality below) and then the host reveals a different door which is guaranteed to have a goat behind it. 
Is it in your best interest to switch doors? 

We setup:

```julia
using Distributions

car = causify(DiscreteUniform(1, 3))
your_choice = @causify :constants 1
host = @causify rand(setdiff(1:3, (car, your_choice)))
wins = @causify your_choice == car
```

We have already created the causal diagram needed to answer the question, so we can just simulate the answers. 

```julia
stay = simulate(100_000, wins);
sum(stay) / length(stay) # ≈ 1/3

switch, _ = simulate(100_000, wins, host) do
    other_door = only(setdiff(1:3, (resolve!(your_choice), resolve!(host))))
    setvalue!(your_choice, other_door)
end;
sum(switch) / length(switch) # ≈ 2/3
```

Alternatively, instead of intervening, we can condition on what we saw (the host opened door 3 for example) using our conditioning operator `|`. 

```julia
saw = @causify host == 3
car_behind_2 = @causify car == 2

outcomes = collect(skipmissing(simulate(100_000, car_behind_2 | saw)));
sum(outcomes) / length(outcomes) # ≈ 2/3
```

This final conditioning operator uses rejection sampling and can give sparse information if the event upon which we condition is unlikely. 

## Causal analysis: surgery, the do-calculus and data

The DAG behind your variables can also be reasoned about directly. 

Graph surgery cuts arrows in place, by swapping an imposter (an independent `replicate`) into the dependencies, and restores them afterwards. Cutting the arrows out of a variable needs a root, because a variable's effects are stored in the effects themselves. 

```julia
u = causify(Bernoulli(0.5))
x = @causify rand() < (u ? 0.8 : 0.2)
m = @causify rand() < (x ? 0.9 : 0.1)
y = @causify rand() < (m ? (u ? 0.9 : 0.5) : (u ? 0.4 : 0.1))

cutincoming(x) do       # the graph without arrows into x
    simulate(10, x, y)
end
cutoutgoing(y, x) do    # the graph without arrows out of x, within y's dependencies
    isdseparated(x, y)  # false: x ← u → y is still open
end
```

On top of these sit `isdseparated`, the three rules of the do-calculus (`dorule1`, `dorule2`, `dorule3`), the back-door criterion (`isbackdoor`) and S-admissibility for transport (`isadmissible`).

Name the variables you have data on, and every other variable is latent. `identify` then finds a formula for an effect (the ID algorithm), and `estimate` evaluates it on discrete data: 

```julia
formula = identify(y, x, (; x, m, y)) # Σ_{m} P(m | x) [Σ_{x} P(x) P(y | x, m)]

xs, ms, ys = simulate(100_000, x, m, y)
estimate(formula, (; x = xs, m = ms, y = ys), (y = true, x = true)) # ≈ 0.655, though u is never observed
```

`transport(y, x, observed, differs)` does the same for a target domain. It combines observations from the target with an experiment on `x` from a source domain, where `differs` lists the variables whose mechanisms differ between the two.

Finally, the DAG can be checked against data. `implications` lists the conditional independencies that the DAG implies between observed variables. `consistency` tests each against data with its conditional mutual information. 

```julia
consistency((; u, x, m, y), (; u = us, x = xs, m = ms, y = ys)) # a small p-value contradicts the DAG
```
