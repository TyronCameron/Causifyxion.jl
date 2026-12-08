@testset "Separation" begin
    @testset "isdseparated: chains, forks and colliders" begin
        a = causify(Normal(0,1))
        b = @causify a + 1
        c = @causify b + 1
        @test !isdseparated(a, c)
        @test isdseparated(a, c, b)

        f = causify(Normal(0,1))
        l = @causify f + 1
        r = @causify f - 1
        @test !isdseparated(l, r)
        @test isdseparated(l, r, f)

        p = causify(Normal(0,1))
        q = causify(Normal(0,1))
        k = @causify p + q
        d = @causify k^2
        @test isdseparated(p, q)
        @test !isdseparated(p, q, k)
        @test !isdseparated(p, q, d)

        @test !isdseparated(a, a)
        @test isdseparated((a, f), (r, p), (b, f))
    end

    @testset "isdseparated: M-bias" begin
        u1 = causify(Normal(0,1))
        u2 = causify(Normal(0,1))
        x = @causify u1 + randn()
        m = @causify u1 + u2
        y = @causify x + u2
        @test isbackdoor(y, x, ())
        @test !isbackdoor(y, x, m)
        @test isbackdoor(y, x, (m, u1))
        @test isdseparated(x, u2)
        @test !isdseparated(x, u2, m)
    end

    @testset "do-calculus on the front-door graph" begin
        u = causify(Normal(0,1))
        x = @causify u + randn()
        m = @causify x + randn()
        y = @causify m + u

        @test dorule2(m, (), x)
        @test !dorule2(y, (), x)
        @test dorule2(y, (), m, x)
        @test !dorule2(y, (), m)
        @test dorule3(x, (), m)
        @test !dorule3(y, (), x)
        @test dorule3(y, m, x)
        @test dorule1(m, x, u)
        @test !dorule1(y, x, u)

        @test !isbackdoor(y, x, ())
        @test isbackdoor(y, x, u)
        @test !isbackdoor(y, x, m)
        @test isbackdoor(y, m, x)
    end

    @testset "rules leave the graph intact" begin
        u = causify(Normal(0,1))
        x = @causify u + randn()
        y = @causify x + u
        dorule2(y, (), x)
        dorule3(y, (), x)
        isbackdoor(y, x, u)
        @test dependson(x, u) && dependson(y, x) && dependson(y, u)
    end

    @testset "isadmissible" begin
        z = causify(Normal(0,1))
        x = @causify z + randn()
        y = @causify x + z
        @test isadmissible(y, x, z, z)
        @test !isadmissible(y, x, (), z)
        @test isadmissible(y, x, (), ())
        @test !isadmissible(y, x, z, y)
    end
end
