using Statistics: cor

@testset "Surgery" begin
    @testset "cutincoming! detaches the causes and restore! puts them back" begin
        a = causify(Normal(0,1))
        x = @causify a + 0.01 * randn()
        y = @causify x + 0.01 * randn()

        cut = cutincoming!(x)
        @test !dependson(x, a)
        @test dependson(y, x)
        as, xs = simulate(5_000, a, x)
        @test abs(cor(as, xs)) < 0.1

        restore!(cut)
        @test dependson(x, a)
        as, xs = simulate(5_000, a, x)
        @test cor(as, xs) > 0.99
    end

    @testset "cutoutgoing! detaches the effects but keeps the canonical node" begin
        a = causify(Normal(0,1))
        x = @causify a + 0.01 * randn()
        y = @causify x + 0.01 * randn()
        z = @causify x + y

        cut = cutoutgoing!(z, x)
        @test dependson(x, a)
        @test !any(node -> node === x, Causifyxion.children(y))
        @test !any(node -> node === x, Causifyxion.children(z))
        xs, ys = simulate(5_000, x, y)
        @test abs(cor(xs, ys)) < 0.1

        restore!(cut)
        @test any(node -> node === x, Causifyxion.children(y))
        xs, ys = simulate(5_000, x, y)
        @test cor(xs, ys) > 0.99
    end

    @testset "scoped forms restore the graph, even on error" begin
        a = causify(Normal(0,1))
        x = @causify a + 1
        y = @causify x + 1

        @test cutincoming(() -> dependson(x, a), x) == false
        @test dependson(x, a)
        @test cutoutgoing(() -> dependson(y, x), y, x) == false
        @test dependson(y, x)

        @test_throws ErrorException cutoutgoing(() -> error("boom"), y, x)
        @test dependson(y, x)
    end

    @testset "cutoutgoing! accepts a tuple of roots" begin
        x = causify(Normal(0,1))
        y = @causify x + 1
        w = @causify x - 1

        cutoutgoing((y, w), x) do
            @test !dependson(y, x)
            @test !dependson(w, x)
        end
        @test dependson(y, x) && dependson(w, x)
    end
end
