using Causifyxion: distribution

@testset "Information" begin
    @testset "entropy and mutual information" begin
        @test entropy(distribution([1, 2, 1, 2])) ≈ log(2)
        @test entropy(distribution([1, 1, 1])) == 0.0

        x = [1, 1, 2, 2]
        @test mutualinformation(x, x) ≈ log(2)
        @test mutualinformation(x, [1, 2, 1, 2]) ≈ 0.0 atol = 1e-12
        @test mutualinformation(x, [1, 2, 1, 2], [1, 2, 1, 2]) ≈ 0.0 atol = 1e-12
        @test mutualinformation([1, 2, 1, 2], [1, 2, 2, 1], x) ≈ log(2)
    end

    @testset "implications" begin
        u = causify(Bernoulli(0.5))
        x = @causify rand() < (u ? 0.8 : 0.2)
        m = @causify rand() < (x ? 0.9 : 0.1)
        y = @causify rand() < (m ? (u ? 0.9 : 0.5) : (u ? 0.4 : 0.1))

        @test isempty(implications((; x, m, y)))
        @test implications((; u, x, m, y)) == [(a = :u, b = :m, given = [:x]), (a = :x, b = :y, given = [:u, :m])]
    end

    @testset "consistency" begin
        a = causify(Bernoulli(0.5))
        b = @causify rand() < (a ? 0.8 : 0.3)
        c = @causify rand() < (b ? 0.7 : 0.2)
        as, bs, cs = simulate(50_000, a, b, c)
        data = (; a = as, b = bs, c = cs)

        (; information, pvalue) = only(consistency((; a, b, c), data))
        @test information < 1e-3
        @test pvalue > 1e-4

        wrong = causify(Bernoulli(0.5))
        (; a, b, given, pvalue) = only(consistency((; a = wrong, c), data))
        @test (a, b, given) == (:a, :c, Symbol[])
        @test pvalue < 1e-6
    end
end
