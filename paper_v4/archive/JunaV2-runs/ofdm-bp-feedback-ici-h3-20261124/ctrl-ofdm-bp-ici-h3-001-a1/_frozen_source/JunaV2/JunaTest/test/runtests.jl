#!/usr/bin/env julia

using Test
using TOML

const TEST_ROOT = @__DIR__
const CATALOG = TOML.parsefile(joinpath(TEST_ROOT, "suites.toml"))["suite"]

function print_catalog()
    println("JunaTest suites")
    for suite in CATALOG
        marker = get(suite, "ci", false) ? "ci" : "manual"
        println(rpad(suite["key"], 24), rpad(marker, 9), suite["title"])
    end
end

function select_suites(arguments)
    selectors = lowercase.(arguments)
    if isempty(selectors) || selectors == ["ci"]
        return filter(suite -> get(suite, "ci", false), CATALOG)
    end
    if selectors == ["all"]
        return CATALOG
    end
    if selectors == ["list"]
        print_catalog()
        return Dict{String, Any}[]
    end

    selected = filter(CATALOG) do suite
        searchable = lowercase(join((
            suite["key"], suite["file"], suite["title"], suite["origin"]), " "))
        any(selector -> occursin(selector, searchable), selectors)
    end
    isempty(selected) && error("no JunaTest suite matches: $(join(arguments, ", "))")
    selected
end

selected = select_suites(ARGS)
if !isempty(selected)
    @testset "JunaTest" begin
        for suite in selected
            @testset "$(suite["key"]): $(suite["title"])" begin
                include(joinpath(TEST_ROOT, suite["file"]))
            end
        end
    end
end
