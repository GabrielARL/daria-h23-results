using Test, LinearAlgebra, Random, FFTW, JunaCore, TOML
include(joinpath(@__DIR__, "..", "..", "experiments", "two_lfm", "frontend.jl"))
using .TwoLFM

# Independent continuous waveform, including finite chirp envelopes.
function lfm_fixture(; delay=37.3, scale=1.003, cfo=25000*(1/scale-1), gain=1.0+0im, g=TwoLFM.Geometry())
    function reference(t)
        q = t
        direction = 1
        if t >= g.tail_start
            q = t-g.tail_start
            direction = -1
        elseif g.payload_start <= t < g.payload_start+g.payload_samples
            q = t-g.payload_start
            return (cis(2pi*0.07q)+0.4cis(-2pi*0.17q))/sqrt(1.16)
        end
        0 <= q < g.chirp_samples || return 0.0im
        envelope = sinpi(q/g.chirp_samples)^2
        envelope*cispi(direction*g.bandwidth*(q-g.chirp_samples/2)^2/g.chirp_samples)
    end
    rx = ComplexF64[gain*reference((t-delay)/scale)*cis(2pi*cfo*t/g.fs) for t in 0:g.packet_samples+599]
    expected = ComplexF64[gain*reference(g.payload_start+t) for t in 0:g.payload_samples-1]
    (;g,rx,expected,delay,scale,cfo)
end

@testset "two LFM timing, scale and CFO from known chirps" begin
    for scale in (1.0,0.997,1.003,1.001,0.9951,1.0049)
        cfo=25000*(1/scale-1)
        f=lfm_fixture(;scale,cfo)
        saved=copy(f.rx)
        a=TwoLFM.acquire(f.rx,f.g)
        @test a.diagnostics.acquired
        @test abs(a.diagnostics.timing_samples-f.delay) < 0.25
        @test abs(a.diagnostics.time_scale-f.scale) < 3e-5
        @test abs(a.diagnostics.frequency_offset_hz-f.cfo) < 0.15
        @test norm(a.waveform[65:7600]-f.expected[65:7600])/norm(f.expected[65:7600]) < 0.07
        @test length(a.waveform)==9600
        @test all(iszero,a.waveform[7681:end])
        @test f.rx==saved
        @test !a.diagnostics.cp_used && !a.diagnostics.data_pilots_used
        @test a.diagnostics.model_order==1
        candidates=a.diagnostics.candidate_corrections
        @test getproperty.(candidates,:id)==[:original_single,:best_single,:two_arrival]
        @test a.diagnostics.bic_selected_id==:best_single
        chosen=only(filter(c->c.id==a.diagnostics.bic_selected_id,candidates))
        @test chosen.parameters==[a.diagnostics.timing_samples,
            chosen.parameters[2],a.diagnostics.frequency_offset_hz]
        @test a.diagnostics.pilot_guard===nothing
    end
end

@testset "excluded pilot prediction and candidate selection" begin
    nc=64; np=16
    carriers=[[4,12,20,28,36,44,52,60] for _ in 1:2]
    pilots=[[cispi(mod(k,4)/2) for k in 1:8] for _ in 1:2]
    tones=[randn(MersenneTwister(501+s),ComplexF64,nc) for s in 1:2]
    for s in 1:2, (i,k) in enumerate(carriers[s])
        tones[s][k]=(0.8+0.02k+0.3im)*pilots[s][i]
    end
    frame(v)=vcat((let x=ifft(y); [x[end-np+1:end];x] end for y in v)...)
    waveform=frame(tones)
    options=(;nc,np,pilot_carriers=carriers,pilot_symbols=pilots)
    score=TwoLFM.pilot_prediction_score(waveform;options...)
    # Interior pilots have an exactly linear frequency response. Endpoint
    # prediction uses its nearest remaining pilot, as in baseline variance.
    @test all(maximum(abs.(p[2:end-1]-tones[s][carriers[s][2:end-1]]))<1e-12
        for (s,p) in enumerate(score.predicted_pilots))
    @test score.score>0 && isfinite(score.score)
    for gain in (0.2-0.7im, 1e-100+0im, 1e100+0im)
        other=TwoLFM.pilot_prediction_score(gain*waveform;options...)
        @test other.score ≈ score.score rtol=1e-12
    end
    changed=deepcopy(tones)
    for s in 1:2, k in setdiff(1:nc,carriers[s])
        changed[s][k]=randn(MersenneTwister(900+s*nc+k),ComplexF64)
    end
    @test TwoLFM.pilot_prediction_score(frame(changed);options...).score ≈ score.score atol=1e-14
    changed=deepcopy(tones); changed[1][carriers[1][4]]+=0.3-0.6im
    perturbed=TwoLFM.pilot_prediction_score(frame(changed);options...)
    @test perturbed.predicted_pilots[1][4] ≈ score.predicted_pilots[1][4] atol=1e-12
    @test perturbed.score>score.score
    @test !isfinite(TwoLFM.pilot_prediction_score(zero(waveform);options...).score)
    @test_throws ArgumentError TwoLFM.pilot_prediction_score(waveform;options...,nc=0)
    @test_throws ArgumentError TwoLFM.pilot_prediction_score(waveform;options...,np=-1)
    @test_throws ArgumentError TwoLFM.pilot_prediction_score(waveform[1:20];options...)
    @test_throws ArgumentError TwoLFM.pilot_prediction_score(fill(NaN+0im,length(waveform));options...)
    @test_throws ArgumentError TwoLFM.pilot_prediction_score(waveform;options...,
        pilot_carriers=[[4,4,20],carriers[2]],pilot_symbols=[ones(3),pilots[2]])
    @test_throws ArgumentError TwoLFM.pilot_prediction_score(waveform;options...,
        pilot_carriers=[[4,20],carriers[2]],pilot_symbols=[ones(2),pilots[2]])
    @test_throws ArgumentError TwoLFM.pilot_prediction_score(waveform;options...,
        pilot_symbols=[zeros(8),pilots[2]])
    rows=[(id=:original_single,score=0.2,eligible=true),
        (id=:best_single,score=0.4,eligible=true),(id=:two_arrival,score=0.6,eligible=true)]
    @test TwoLFM.select_pilot_candidate(rows;bic_selected_id=:two_arrival).selected_id==:original_single
    @test TwoLFM.select_pilot_candidate(rows;bic_selected_id=:two_arrival,relative_margin=0.8).selected_id==:two_arrival
    tied=[merge(r,(;score=0.2)) for r in rows]
    @test TwoLFM.select_pilot_candidate(tied;bic_selected_id=:two_arrival).selected_id==:two_arrival
    invalid=[merge(r,(;eligible=false)) for r in rows]
    @test TwoLFM.select_pilot_candidate(invalid;bic_selected_id=:two_arrival).status==:no_eligible_candidate
    @test_throws ArgumentError TwoLFM.select_pilot_candidate(rows;bic_selected_id=:missing)
    @test_throws ArgumentError TwoLFM.select_pilot_candidate(rows;bic_selected_id=:two_arrival,relative_margin=-1)
    @test_throws ArgumentError TwoLFM.select_pilot_candidate([rows;rows[1]];bic_selected_id=:two_arrival)
end

@testset "common LFM motion with changing multipath gains" begin
    # Independent continuous two-path waveform; neither payload nor CP exists.
    # The weaker arrival remains visible at both chirps, but the stronger
    # arrival may switch. Acquisition must associate their common delays.
    g=TwoLFM.Geometry(); delay=37.3; fc=25000.0
    function known_chirp(q,direction)
        0<=q<g.chirp_samples || return 0.0im
        sin(pi*q/g.chirp_samples)^2 *
            exp(im*direction*pi*g.bandwidth/g.chirp_samples*(q-g.chirp_samples/2)^2)
    end
    for frequency in (2.0,-75.0), separation in (3.0,4.0), weak in (0.1,0.4), mode in (:fixed,:swapped,:reverse)
        scale=1/(1+frequency/fc)
        front=mode==:reverse ? (weak,1.0) : (1.0,weak)
        tail=mode==:swapped ? (weak,1.0) : (1.0,weak)
        function arrival(t,path)
            q=(t-delay-(path-1)*separation)/scale
            front[path]*known_chirp(q,1)+tail[path]*known_chirp(q-g.tail_start,-1)
        end
        rx=ComplexF64[(arrival(t,1)+arrival(t,2))*cis(2pi*frequency*t/g.fs) for t in 0:10199]
        a=TwoLFM.acquire(rx,g;fc)
        @test a.diagnostics.acquired
        @test abs(a.diagnostics.frequency_offset_hz-frequency)<0.15
        @test abs(a.diagnostics.time_scale-scale)<1e-5
        @test !a.diagnostics.cp_used && !a.diagnostics.data_pilots_used
        @test a.diagnostics.model_order==2
        @test a.diagnostics.arrival_delays_samples ≈ [delay,delay+separation] atol=0.02
        fit=TwoLFM.arrival_fit(rx,g,[delay,delay+separation,(scale-1)*g.tail_start],
                             [0:600,9060:9800];fc)
        @test fit.cost<1e-12
        @test fit.gains[1] ≈ collect(front) atol=1e-10
        @test fit.gains[2] ≈ collect(tail) atol=1e-10
    end
    # Equal magnitudes with independent endpoint phases do not supply a
    # strongest-path cue. Both shared arrivals must still be recovered.
    frequency=80.0; scale=1/(1+frequency/fc); separation=5.5
    front=(cis(0.3),cis(-0.8)); tail=(cis(1.2),cis(-1.1))
    function equal_arrival(t,path)
        q=(t-delay-(path-1)*separation)/scale
        front[path]*known_chirp(q,1)+tail[path]*known_chirp(q-g.tail_start,-1)
    end
    rx=ComplexF64[(equal_arrival(t,1)+equal_arrival(t,2))*cis(2pi*frequency*t/g.fs) for t in 0:10199]
    a=TwoLFM.acquire(rx,g;fc)
    @test a.diagnostics.acquired && a.diagnostics.model_order==2
    @test abs(a.diagnostics.frequency_offset_hz-frequency)<0.15
    @test a.diagnostics.arrival_delays_samples ≈ [delay,delay+separation] atol=0.02
end

@testset "LFM failure and input geometry" begin
    g=TwoLFM.Geometry()
    @test g.packet_samples==9600
    @test g.payload_start==960 && g.tail_start==9120
    @test_throws ArgumentError TwoLFM.Geometry(;chirp_samples=2000)
    @test_throws ArgumentError TwoLFM.acquire(fill(NaN+0im,10000),g)
    @test_throws ArgumentError TwoLFM.acquire(zeros(ComplexF64,100),g)
    empty=TwoLFM.acquire(zeros(ComplexF64,10000),g).diagnostics
    noise=TwoLFM.acquire(randn(MersenneTwister(81),ComplexF64,10000),g).diagnostics
    @test !empty.acquired && empty.model_order==1
    @test !noise.acquired && noise.model_order==1
    f=lfm_fixture()
    incomplete=copy(f.rx); incomplete[9000:end].=0
    @test !TwoLFM.acquire(incomplete,g).diagnostics.acquired
    windows=[0:550,9060:9700]
    # Coincident support columns must remain a valid rank-deficient LS fit.
    same=TwoLFM.arrival_fit(f.rx,g,[f.delay,f.delay,(f.scale-1)*g.tail_start],windows)
    one=TwoLFM.arrival_fit(f.rx,g,[f.delay,(f.scale-1)*g.tail_start],windows)
    @test isfinite(same.cost)
    @test same.cost ≈ one.cost atol=1e-12
end

@testset "two LFM unknown gain, sample budget and payload isolation" begin
    f=lfm_fixture()
    a=TwoLFM.acquire(f.rx,f.g)
    gain=-0.7+0.4im
    b=TwoLFM.acquire(gain*f.rx,f.g)
    @test b.diagnostics.acquired
    @test abs(a.diagnostics.time_scale-b.diagnostics.time_scale)<1e-7
    @test abs(a.diagnostics.frequency_offset_hz-b.diagnostics.frequency_offset_hz)<1e-3
    @test norm(b.waveform-gain*a.waveform)/norm(a.waveform)<1e-3
    payload=[randn(MersenneTwister(34),ComplexF64,7680);zeros(ComplexF64,1920)]
    saved=copy(payload)
    tx=TwoLFM.wrap(payload,f.g)
    @test payload==saved
    @test length(tx)==9600
    @test tx[961:8640]==payload[1:7680]
    @test all(iszero,tx[481:960]) && all(iszero,tx[8641:9120])
    @test tx[9121:end]==conj.(tx[1:480])
    @test sum(abs2,tx[1:480])/480 ≈ sum(abs2,payload[1:7680])/7680
    @test_throws ArgumentError TwoLFM.wrap(ones(ComplexF64,9600),f.g)
    @test_throws ArgumentError TwoLFM.wrap(zeros(ComplexF64,9600),f.g)
    @test_throws ArgumentError TwoLFM.wrap(payload[1:3000],f.g)
    original=TwoLFM.acquire([tx;zeros(ComplexF64,400)],f.g)
    changed=copy(tx); changed[961:8640] .*= cis(1.7)
    other=TwoLFM.acquire([changed;zeros(ComplexF64,400)],f.g)
    @test original.diagnostics.acquired && other.diagnostics.acquired
    @test abs(original.diagnostics.time_scale-other.diagnostics.time_scale)<1e-6
    @test abs(original.diagnostics.frequency_offset_hz-other.diagnostics.frequency_offset_hz)<0.01
end

@testset "common Doppler correction restores all seven payloads" begin
    J=JunaCore
    M=J.Modulations
    options=(;nc=128,np=64,bw=1280/24000,dc0=1,bpc=2,pilot_placement=:before_encoding,
        pilot_ratio=0.0,inner_pilot_ratio=100/310,ldpc_scope=:frame,frame_duration_s=1.0,
        frame_ofdm_symbols=5,frame_crc_bits=16,ldpc_k=310,ldpc_n=1240,ldpc_npc=14,
        ldpc_method=:frame_sparse,ldpc_seed=169616412,bp_iterations=8,
        partial_fft_parts=4,partial_fft_nbands=2,partial_fft_combiner=:anchored,
        joint_steps=2,sync=false,compatibility_profile=:juna)
    m=J.JunaStandard.Modulation(;options...)
    fs=1280.0;fc=25000.0
    bits=rand(MersenneTwister(120),Bool,194)
    base=M.modulate(m,bits,fc,fs)
    g=TwoLFM.Geometry(;fs,chirp_samples=80,guard_samples=80,payload_samples=960,packet_samples=1280)
    tx=TwoLFM.wrap(base,g)
    # Independent continuous evaluation: OFDM samples are evaluated through
    # their Fourier series and the two chirps through their analytic formula.
    coeff=[fft(base[(b-1)*192+65:b*192])/128 for b in 1:5]
    amplitude=sqrt((sum(abs2,base[1:960])/960)/(3/8))
    function signal(t)
        if 160<=t<1120
            u=t-160; b=floor(Int,u/192)+1; q=u-(b-1)*192-64
            return sum(coeff[b][k+1]*cis(2pi*(k<=64 ? k : k-128)*q/128) for k in 0:127)
        end
        direction=t>=1200 ? -1 : 1; q=t>=1200 ? t-1200 : t
        0<=q<80 || return 0.0im
        amplitude*sinpi(q/80)^2*cispi(direction*0.8*(q-40)^2/80)
    end
    scale=1.001;frequency=fc*(1/scale-1);delay=13.2
    rx=ComplexF64[signal((t-delay)/scale)*cis(2pi*frequency*t/fs) for t in 0:1440]
    a=TwoLFM.acquire(rx,g;fc)
    @test a.diagnostics.acquired
    @test !a.diagnostics.cp_used && !a.diagnostics.data_pilots_used
    @test abs(a.diagnostics.frequency_offset_hz-frequency)<0.2
    @test abs(a.diagnostics.time_scale-scale)<1e-5
    @test abs(a.diagnostics.timing_samples-delay)<0.25
    layouts=J.Juna._frame_layouts(m,fs)
    pilot_options=(;nc=128,np=64,pilot_carriers=[l.pilot_idx for l in layouts],
        pilot_symbols=[l.pilot_syms for l in layouts])
    pilot_guard=TwoLFM.pilot_candidate_guard(;pilot_options...)
    guarded=TwoLFM.acquire(rx,g;fc,pilot_guard)
    @test guarded.diagnostics.data_pilots_used
    @test guarded.diagnostics.acquired
    @test abs(guarded.diagnostics.time_scale-scale)<1e-5
    @test abs(guarded.diagnostics.frequency_offset_hz-frequency)<0.2
    @test guarded.diagnostics.bic_selected_id==a.diagnostics.bic_selected_id
    @test guarded.diagnostics.candidate_corrections==a.diagnostics.candidate_corrections
    @test guarded.diagnostics.selected_candidate_id in (:original_single,:best_single,:two_arrival)
    @test guarded.diagnostics.pilot_guard.selected_id==guarded.diagnostics.selected_candidate_id
    @test guarded.diagnostics.pilot_guard.diagnostics.status in (:bic_retained,:pilot_selected)
    @test guarded.diagnostics.pilot_guard.diagnostics.scores[1].id==:original_single
    metrics,_=M.demodulate(m,length(bits),guarded.waveform,fc,fs)
    @test (metrics .> 0)==bits
    retained=TwoLFM.acquire(rx,g;fc,pilot_guard=ctx->ctx.bic_selected_id)
    @test reinterpret(UInt8,retained.waveform)==reinterpret(UInt8,a.waveform)
    @test !retained.diagnostics.pilot_guard.changed
    @test_throws ArgumentError TwoLFM.acquire(rx,g;fc,pilot_guard=ctx->:unknown)
    @test_throws ArgumentError TwoLFM.acquire(rx,g;fc,pilot_guard=ctx->nothing)
    for facade in (J.JunaStandard,J.JunaPartialFFT,J.JunaReceiver6,J.JunaReceiver7,J.JunaJointCWZ)
        method=facade.Modulation(;options...)
        metrics,_=M.demodulate(method,length(bits),a.waveform,fc,fs)
        @test (metrics .> 0)==bits
    end
    @test_throws ArgumentError TwoLFM.acquire(rx,g;fc=0.0)
end

@testset "shared-arrival search covers distinct Doppler minima" begin
    g=TwoLFM.Geometry();fc=25000.0;frequency=40.0
    scale=1/(1+frequency/fc);delay=37.3
    function known_chirp(q,direction)
        0<=q<g.chirp_samples || return 0.0im
        sin(pi*q/g.chirp_samples)^2 *
            exp(im*direction*pi*g.bandwidth/g.chirp_samples*(q-g.chirp_samples/2)^2)
    end
    for separation in (8.0,12.0,16.0), reverse in (false,true)
        front=reverse ? (0.1,1.0) : (1.0,0.1)
        tail=reverse ? (1.0,0.1) : (0.1,1.0)
        function arrival(t,path)
            q=(t-delay-(path-1)*separation)/scale
            front[path]*known_chirp(q,1)+tail[path]*known_chirp(q-g.tail_start,-1)
        end
        rx=ComplexF64[(arrival(t,1)+arrival(t,2))*cis(2pi*frequency*t/g.fs) for t in 0:10199]
        a=TwoLFM.acquire(rx,g;fc)
        @test a.diagnostics.acquired
        @test abs(a.diagnostics.frequency_offset_hz-frequency)<0.15
        @test a.diagnostics.arrival_delays_samples ≈ [delay,delay+separation] atol=0.02
        @test a.diagnostics.fit_residual_fraction<1e-8
    end
end

@testset "N1024V7 one-second frame and pre-encoding pilot budgets" begin
    g=TwoLFM.Geometry()
    for scale in (0.997,1.0,1.003)
        f=lfm_fixture(;g,scale)
        a=TwoLFM.acquire(f.rx,g)
        @test a.diagnostics.acquired
        @test abs(a.diagnostics.timing_samples-f.delay)<0.25
        @test abs(a.diagnostics.time_scale-scale)<3e-5
        @test abs(a.diagnostics.frequency_offset_hz-f.cfo)<0.15
        span=65:g.payload_samples-80
        @test norm(a.waveform[span]-f.expected[span])/norm(f.expected[span])<0.07
        @test length(a.waveform)==9600
        @test all(iszero,a.waveform[7681:end])
        @test !a.diagnostics.cp_used && !a.diagnostics.data_pilots_used
    end
    symbols=("sync_profile","compatibility_profile","ldpc_method","pilot_placement", "ldpc_scope","partial_fft_combiner")
    code=nothing
    for (stem,npilots,capacity) in (("p025",25,2284),("p05",51,2024),("p075",76,1774),("p12",122,1314),("p15",153,1004),("p20",204,494))
        config=TOML.parsefile(joinpath(@__DIR__,"..","..","experiments", "two_lfm", "configs", "n1024-$stem.toml"))
        opts=Dict(Symbol(k)=>(k in symbols ? Symbol(v) : v) for (k,v) in config["modem"])
        m=JunaCore.JunaStandard.Modulation(;opts...)
        code!==nothing && (m.code=code)
        bits=rand(MersenneTwister(121),Bool,capacity)
        payload=JunaCore.Modulations.modulate(m,bits,25000.0,9600.0)
        code=JunaCore.Juna._code(m)
        @test config["campaign"]["payload_bits"]==capacity
        @test length(payload)==9600
        @test all(iszero,payload[7681:end])
        @test 5*(m.nc+m.np)==7680
        @test 2*5*1020==m.ldpc_n && m.ldpc_k==2550
        @test 2*5*npilots+capacity+16==m.ldpc_k
        @test config["campaign"]["pilot_fraction"]≈npilots/1020
        tx=TwoLFM.wrap(payload,g)
        @test tx[961:8640]==payload[1:7680]
        @test length(tx)/9600≈1.0
    end
end
