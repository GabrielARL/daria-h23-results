isdefined(@__MODULE__,:IRISOFDMJuliaSpeed) || include("IRISOFDMJuliaSpeed.jl")
module IRISOFDMReceiverOverlay
using ..IRISOFDMJuliaSpeed
using SHA
import JadeJcade
export candidate, Runtime, verify_sources
const Speed=IRISOFDMJuliaSpeed
const SOURCE_DIR=dirname(Speed.SOURCE_PATH)
const SOURCE_HASHES=Dict(
    "common.jl"=>"e19c242157070d88e1b64e841ac718a57f2b2759c40a97271244919780d19ba3",
    "baseline_likelihood.jl"=>"920c8ce007e744e4538fbf11af60dfc1724b4af90fedaa5e3ca94c9ee6ad1b0f",
    "ofdm_bp_feedback.jl"=>"bf3ea731116c2ceafb382a362ec6aff880876f0eac58085c5552d34004b27707",
    "ofdm_bp_feedback_conformance.jl"=>"627378de3428f3ef0a5890a3adb2cc39280a64985db0ab2823be1019832f1622",
    "ofdm_bp_feedback_ici.jl"=>Speed.SOURCE_SHA256)
function verify_sources()
    for (name,expected) in SOURCE_HASHES
        path=joinpath(SOURCE_DIR,name)
        isfile(path) && bytes2hex(sha256(read(path)))==expected || error("IRIS native source mismatch: $path")
    end
    true
end
verify_sources()

module Runtime
using LinearAlgebra, Random, Statistics, SHA, TOML
using JadeJcade.ReceiverCore.FFTW
import JadeJcade
const LDPC=JadeJcade.LDPC
const Modulations=JadeJcade.Modulations
const Speed=getfield(parentmodule(@__MODULE__),:Speed)
const SOURCE_DIR=getfield(parentmodule(@__MODULE__),:SOURCE_DIR)
include(joinpath(SOURCE_DIR,"common.jl"))
include(joinpath(SOURCE_DIR,"baseline_likelihood.jl"))
include(joinpath(SOURCE_DIR,"ofdm_bp_feedback.jl"))
include(joinpath(SOURCE_DIR,"ofdm_bp_feedback_conformance.jl"))
include(joinpath(SOURCE_DIR,"ofdm_bp_feedback_ici.jl"))

_kernel!(cache,problem)=get!(() -> Speed.Kernel(problem),cache,problem)
function _optimized_ici_crossfit(cache,problem,initial_responses,soft;data_weight_cap,parameters)
    Speed.crossfit!(_kernel!(cache,problem),initial_responses,soft;data_weight_cap,parameters)
end
function _optimized_ici_channel_metrics(cache,m,code,problems,responses,softs;folds=3)
    kernels=[_kernel!(cache,problem) for problem in problems]
    Speed.channel_metrics!(zeros(code.n),falses(code.n),m,code,kernels,responses,softs;folds)
end
end

# Clone precisely one hash-pinned native candidate AST. Only its two channel
# kernel calls change; initialization, persistent BP, budgets, stopping,
# certificates, round selection, traces and returned fields are unchanged.
function install_overlay!()
    parsed=Meta.parseall(read(joinpath(SOURCE_DIR,"ofdm_bp_feedback_ici.jl"),String))
    original=only(filter(parsed.args) do node
        node isa Expr && node.head==:function && node.args[1] isa Expr &&
            node.args[1].head==:call && node.args[1].args[1]==:_ofdm_bp_feedback_ici_candidate
    end)
    clone=deepcopy(original)
    clone.args[1].args[1]=:_ofdm_bp_feedback_ici_candidate_optimized
    substitutions=Dict(:_ofdm_bp_feedback_ici_crossfit=>:_optimized_ici_crossfit,
        :_ofdm_bp_feedback_ici_channel_metrics=>:_optimized_ici_channel_metrics)
    changed=Ref(0)
    function rewrite!(node)
        node isa Expr || return
        if node.head==:call && node.args[1] isa Symbol && haskey(substitutions,node.args[1])
            node.args[1]=substitutions[node.args[1]]
            position=length(node.args)>=2 && node.args[2] isa Expr && node.args[2].head==:parameters ? 3 : 2
            insert!(node.args,position,:speed_cache)
            changed[]+=1
        end
        foreach(rewrite!,node.args)
    end
    rewrite!(clone.args[2])
    changed[]==2 || error("the pinned native ICI candidate's kernel call structure changed")
    pushfirst!(clone.args[2].args,:(speed_cache=IdDict{Any,Any}()))
    Core.eval(Runtime,clone)
    true
end
install_overlay!()

"""Run the native ICI candidate; `optimize=true` selects the output-equivalent overlay.

The shared source package supplies the frozen Standard-OFDM runtime, including
both its legacy and pilot-variance likelihood front ends.
"""
function candidate(m::Runtime.Modulation,code::Runtime._Code,layouts,observations;
                   optimize::Bool=false,kwargs...)
    optimize ? Runtime._ofdm_bp_feedback_ici_candidate_optimized(m,code,layouts,observations;kwargs...) :
        Runtime._ofdm_bp_feedback_ici_candidate(m,code,layouts,observations;kwargs...)
end
end
