effect(y, x, value; n = 100_000) = count(simulate(n, y) do; setvalue!(x, value) end) / n

@testset "Identification" begin
    @testset "front door" begin
        u = causify(Bernoulli(0.5))
        x = @causify rand() < (u ? 0.8 : 0.2)
        m = @causify rand() < (x ? 0.9 : 0.1)
        y = @causify rand() < (m ? (u ? 0.9 : 0.5) : (u ? 0.4 : 0.1))

        formula = identify(y, x, (; x, m, y))
        @test formula isa Formula
        @test string(formula) == "Σ_{m} P(m | x) [Σ_{x} P(x) P(y | x, m)]"

        xs, ms, ys = simulate(200_000, x, m, y)
        data = (; x = xs, m = ms, y = ys)
        @test estimate(formula, data, (y = true, x = true)) ≈ 0.655 atol = 0.01
        @test estimate(formula, data, (y = true, x = false)) ≈ 0.295 atol = 0.01
        @test effect(y, x, true) ≈ 0.655 atol = 0.01
    end

    @testset "back door" begin
        z = causify(Bernoulli(0.3))
        x = @causify rand() < (z ? 0.8 : 0.3)
        y = @causify rand() < (x ? 0.6 : 0.2) + (z ? 0.3 : 0.0)

        formula = identify(y, x, (; z, x, y))
        @test string(formula) == "Σ_{z} P(z) P(y | z, x)"
        zs, xs, ys = simulate(200_000, z, x, y)
        @test estimate(formula, (; z = zs, x = xs, y = ys), (y = true, x = true)) ≈ effect(y, x, true) atol = 0.01
    end

    @testset "bow arc is not identifiable" begin
        u = causify(Bernoulli(0.5))
        x = @causify rand() < (u ? 0.8 : 0.2)
        y = @causify rand() < (x == u ? 0.8 : 0.2)
        @test_throws NotIdentifiableError identify(y, x, (; x, y))
        @test sprint(showerror, NotIdentifiableError([:x, :y], [:y])) == "Not identifiable: hedge formed by {x, y} and {y}"
        @test identify(y, x, (; u, x, y)) isa Formula
        @test_throws ArgumentError identify(y, x, (; u, x))
    end

    @testset "napkin" begin
        u1 = causify(Bernoulli(0.5))
        u2 = causify(Bernoulli(0.5))
        w1 = @causify rand() < (u1 ? 0.7 : 0.3) * (u2 ? 1.0 : 0.6)
        w2 = @causify rand() < (w1 ? 0.8 : 0.2)
        x = @causify rand() < (w2 ? 0.7 : 0.2) + (u1 ? 0.2 : 0.0)
        y = @causify rand() < (x ? 0.6 : 0.2) + (u2 ? 0.3 : 0.0)

        formula = identify(y, x, (; w1, w2, x, y))
        w1s, w2s, xs, ys = simulate(400_000, w1, w2, x, y)
        data = (; w1 = w1s, w2 = w2s, x = xs, y = ys)
        @test_throws ArgumentError estimate(formula, data, (y = true, x = true))
        @test estimate(formula, data, (y = true, x = true, w2 = true)) ≈ 0.75 atol = 0.015
        @test estimate(formula, data, (y = true, x = true, w2 = false)) ≈ 0.75 atol = 0.015
        @test estimate(formula, data, (y = true, x = false, w2 = true)) ≈ 0.35 atol = 0.015
    end

    @testset "transport" begin
        function domain(pz)
            u = causify(Bernoulli(0.5))
            z = causify(Bernoulli(pz))
            x = @causify rand() < (u ? 0.7 : 0.3)
            y = @causify rand() < (x ? 0.5 : 0.1) + (z ? 0.3 : 0.0) + (u ? 0.1 : 0.0)
            return (; u, z, x, y)
        end
        source = domain(0.2)
        target = domain(0.7)
        (; z, x, y) = target

        @test_throws NotIdentifiableError identify(y, x, (; z, x, y))
        formula = transport(y, x, (; z, x, y), z)
        @test string(formula) == "Σ_{z} P*(z) P(y | do(x), z)"
        @test_throws NotIdentifiableError transport(y, x, (; z, x, y), y)

        zs, xs, ys = simulate(200_000, target.z, target.x, target.y)
        observational = (; z = zs, x = xs, y = ys)
        zs, xs, ys = simulate(200_000, source.z, source.x, source.y) do
            setvalue!(source.x, rand(Bool))
        end
        experimental = (; z = zs, x = xs, y = ys)

        truth = effect(target.y, target.x, true)
        @test truth ≈ 0.76 atol = 0.01
        @test estimate(formula, observational, (y = true, x = true); source = experimental) ≈ truth atol = 0.01
    end
end
