using Test, Random, LinearAlgebra, Statistics, FFTW, JunaCore
include(joinpath(@__DIR__,"support", "baseline_likelihood.jl"))
const BL=BaselineLikelihood
const BLJ=JunaCore.Juna
const BLM=JunaCore.Modulations

function bl_modem(scope;parts=4,mode=:standard)
    frame=scope===:frame
    BLJ.Modulation(;mode,nc=64,np=16,bpc=2,bw=640/24000,dc0=1,
        ldpc_n=frame ? 240 : 120,ldpc_k=frame ? 60 : 30,
        ldpc_npc=3,ldpc_method=:frame_sparse,ldpc_scope=scope,
        frame_ofdm_symbols=frame ? 2 : 0,frame_duration_s=.25,
        pilot_placement=:before_encoding,pilot_ratio=0.0,inner_pilot_ratio=.8,
        partial_fft_parts=parts,partial_fft_nbands=1,bp_iterations=8)
end

@testset "Baseline likelihood calibration" begin
    @testset "Independent QPSK likelihood and physical scaling" begin
        rng=Xoshiro(4352)
        # This one-tone fixture supplies known h and complex variance directly.
        layout=(;coded_idx=[1],bit_indices=reshape([1,2],2,1))
        m=(;bpc=2);code=(;n=2);variant=last(BL.VARIANTS)
        alphabet=[(1+im)/sqrt(2),(1-im)/sqrt(2),(-1+im)/sqrt(2),(-1-im)/sqrt(2)]
        for gain in (0im,.001+.002im,.7-.3im), variance in (.1,1.3)
            y=.6+.8im
            make(y,h,g2)= (;reference_gain=[g2],response=[[h]],carriers=[[y]],
                equalized=[[abs(h)>eps() ? y/h : y]],beta=[.02])
            front=make(y,gain,max(abs2(gain),eps()))
            got=BL.inputs(m,code,[layout],front,[variance],variant)
            weights=exp.(-abs2.(y.-gain.*alphabet)./variance)
            expected=[log(sum(weights[real.(alphabet).>0])/sum(weights[real.(alphabet).<0])),
                      log(sum(weights[imag.(alphabet).>0])/sum(weights[imag.(alphabet).<0]))]
            @test got ≈ expected atol=1e-12
            @test BL.inputs(m,code,[layout],front,[2variance],variant) ≈ got/2 atol=1e-12
            a=.4+.7im
            scaled=make(a*y,a*gain,abs2(a)*front.reference_gain[1])
            @test BL.inputs(m,code,[layout],scaled,[abs2(a)*variance],variant) ≈ got atol=1e-12
            gain==0 && @test got==zeros(2)
            @test_throws ArgumentError BL.inputs(m,code,[layout],front,[0.0],variant)
            @test_throws ArgumentError BL.inputs(m,code,[layout],front,[NaN],variant)
        end
        # Nonunit diagnostic weights and unequal segments detect a spurious
        # division by the number of views, or a missing combiner-energy factor.
        mfft=BLJ.Modulation(nc=65,np=0,partial_fft_parts=3)
        w=ComplexF64[1,.4im,1.7-.2im];time_variance=.13
        samples=zeros(ComplexF64,65,600)
        for draw in axes(samples,2)
            noise=sqrt(time_variance)*randn(rng,ComplexF64,65)
            parts=BLJ._branch_observations(mfft,noise)
            samples[:,draw]=vec(transpose(w)*parts)
        end
        expected=time_variance*sum(abs2(w[p])*(last(BLJ._part_bounds(65,3,p))-first(BLJ._part_bounds(65,3,p))+1) for p in 1:3)
        @test mean(abs2,samples) ≈ expected rtol=.04
    end

    @testset "Unchanged decoder and one-segment reduction in both scopes" begin
        for scope in (:block,:frame)
            m=bl_modem(scope;parts=1);code=BLJ._code(m)
            layouts=scope===:frame ? BLJ._frame_layouts(m,640.) : [BLJ._layout(m,640.)]
            bits=rand(Xoshiro(770),Bool,BLM.bitspersymbol(m))
            clean=BLM.modulate(m,bits,25000.,640.)
            noise=.018randn(Xoshiro(778),ComplexF64,length(clean))
            for waveform in (clean,.7exp(.3im).*clean+noise)
                obs=BLJ._frame_observations(m,waveform,length(layouts));before=deepcopy(obs)
                standard=BL.front_end(m,layouts,obs;mode=:standard)
                pfft=BL.front_end(m,layouts,obs;mode=:pfft)
                sv=BL.pilot_variance(m,layouts,obs,standard;mode=:standard)
                pv=BL.pilot_variance(m,layouts,obs,pfft;mode=:pfft)
                frozen=BL.pilot_variance(m,layouts,obs,pfft;mode=:pfft,refit=false)
                @test pv.variance ≈ sv.variance rtol=1e-10 atol=1e-13
                @test frozen.variance ≈ sv.variance rtol=1e-10 atol=1e-13
                legacy=scope===:frame ? first(BLJ._frame_channel_metrics_from_equalized(m,code,layouts,standard.equalized)) :
                    first(BLJ._channel_metrics_from_equalized(m,code.n,only(layouts),only(standard.equalized)))
                for variant in BL.VARIANTS
                    a=BL.inputs(m,code,layouts,standard,sv.variance,variant)
                    b=BL.inputs(m,code,layouts,pfft,pv.variance,variant)
                    @test a ≈ b rtol=1e-9 atol=1e-6
                    ia=clamp.(a,-20.,20.);ib=clamp.(b,-20.,20.)
                    BLJ._apply_inner_clamps!(m,code,ia);BLJ._apply_inner_clamps!(m,code,ib)
                    da=BLJ._bp_decode(m,code,-ia);db=BLJ._bp_decode(m,code,-ib)
                    @test (da.lpost_metric.>0)==(db.lpost_metric.>0)
                    if variant.name=="v0g0q0"
                        @test clamp.(a,-20.,20.) ≈ -legacy atol=1e-14
                        old=BLJ._bp_decode(m,code,legacy)
                        @test old.lpost_metric ≈ da.lpost_metric atol=1e-12
                    end
                    if waveform===clean
                        payload=Vector{Float64}(undef,length(bits))
                        BLJ._write_payload_metrics!(payload,1,m,code,da.lpost_metric,length(bits))
                        @test (payload.>0)==bits
                    end
                end
                @test obs==before
            end
        end
    end

    @testset "Pilot exclusion removes combiner training dependence" begin
        m=bl_modem(:frame;mode=:pfft);layouts=BLJ._frame_layouts(m,640.)
        obs=[randn(Xoshiro(813+s),ComplexF64,4,64) for s in eachindex(layouts)]
        held=layouts[1].pilot_idx[3]
        before=deepcopy(obs);layout_before=deepcopy(layouts)
        w=BL.excluded_weights(m,layouts,obs,held)
        changed=deepcopy(obs)
        for y in changed
            y[:,held].+=ComplexF64[90+30im,-71+9im,22im,17-45im]
        end
        alternative=BL.excluded_weights(m,layouts,changed,held)
        @test alternative==w
        for s in eachindex(layouts)
            a=BL.prediction(layouts[s],vec(transpose(w[s])*obs[s]),held)
            b=BL.prediction(layouts[s],vec(transpose(alternative[s])*changed[s]),held)
            @test a.predicted==b.predicted
            @test a.error!=b.error
        end
        @test obs==before
        @test all(a.pilot_idx==b.pilot_idx && a.pilot_syms==b.pilot_syms for (a,b) in zip(layouts,layout_before))
        front=BL.front_end(m,layouts,obs)
        v=BL.pilot_variance(m,layouts,obs,front)
        scale=.31+.8im;scaled=[scale*y for y in obs]
        next=BL.front_end(m,layouts,scaled)
        nv=BL.pilot_variance(m,layouts,scaled,next)
        @test nv.variance ≈ abs2(scale)*v.variance rtol=1e-12
        code=BLJ._code(m)
        for variant in BL.VARIANTS
            @test BL.inputs(m,code,layouts,front,v.variance,variant) ≈
                BL.inputs(m,code,layouts,next,nv.variance,variant) rtol=1e-10 atol=1e-10
        end
    end
end
