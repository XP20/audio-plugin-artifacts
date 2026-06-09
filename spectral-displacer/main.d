import dplug.client;
import dplug.core;
import dplug.fft.fft;

import std.complex;

mixin(pluginEntryPoints!PluginClient);

// parameter definition
enum : int
{
    paramLow = 0,
    paramHigh = 1,
    paramDisplacement = 2,
    paramRamp = 3,
    paramInverse = 4,
    paramMix = 5,
}

enum FFT_SIZE = 1024;

enum MIN_RAMP = 0.0;
enum DEF_RAMP = 1.0;
enum MAX_RAMP = 4.0;

enum MIN_DISP = 0.01;
enum DEF_DISP = 1.0;
enum MAX_DISP = 10.0;

final class PluginClient : Client
{
public:
nothrow:
@nogc:

    override PluginInfo buildPluginInfo()
    {
        static immutable PluginInfo info = parsePluginInfo(import("plugin.json"));
        return info;
    }

    override Parameter[] buildParameters()
    {
        auto params = makeVec!Parameter();
        // low and high is float to make use of logarithmic scale
        params ~= mallocNew!LogFloatParameter(paramLow, "Low", "", 20.0f, 20_000.0f, 20.0f);
        params ~= mallocNew!LogFloatParameter(paramHigh, "High", "", 20.0f, 20_000.0f, 20_000.0f);
        params ~= mallocNew!LinearFloatParameter(paramDisplacement, "Displacement", "",
            MIN_DISP, MAX_DISP, DEF_DISP);
        params ~= mallocNew!LinearFloatParameter(paramRamp, "Ramp", "",
            MIN_RAMP, MAX_RAMP, DEF_RAMP);
        params ~= mallocNew!BoolParameter(paramInverse, "Inverse", false);
        params ~= mallocNew!LinearFloatParameter(paramMix, "Dry/Wet", "", 0.0f, 1.0f, 1.0f);
        return params.releaseData();
    }

    override LegalIO[] buildLegalIO()
    {
        auto io = makeVec!LegalIO();
        io ~= LegalIO(1, 1);
        io ~= LegalIO(2, 2);
        return io.releaseData();
    }

    override void reset(double sampleRate,
                        int    maxFrames,
                        int    numInputs,
                        int    numOutputs) nothrow @nogc
    {
        _sampleRate = sampleRate;
        _frameCounter = 0;
        _bufPos = 0;

        foreach (ch; 0 .. 2)
            foreach (i; 0 .. FFT_SIZE)
            {
                _inBuf[ch][i] = 0.0f;
                _outBuf[ch][i] = 0.0f;
            }
    }

    override void processAudio(const(float*)[] inputs,
                               float*[]        outputs,
                               int             frames,
                               TimeInfo        info) nothrow @nogc
    {
        import std.algorithm : min, max;

        const int low = cast(int) readParam!float(paramLow);
        const int high = cast(int) readParam!float(paramHigh);
        const float displacement = readParam!float(paramDisplacement);
        const float ramp = readParam!float(paramRamp);
        const bool inverse = readParam!bool(paramInverse);
        const float mix = readParam!float(paramMix);
        const int nch = cast(int) outputs.length;

        foreach (i; 0 .. frames)
        {
            // apply dry/wet mix
            foreach (ch; 0..nch)
            {
                // use _bufPos for _inBuf to match FFT delay
                const float dry = _inBuf[ch][_bufPos];
                const float wet = _outBuf[ch][_bufPos];
                _inBuf[ch][_bufPos] = inputs[ch][i];
                _outBuf[ch][_bufPos] = 0.0f; // reset wet output accumulation

                outputs[ch][i] = dry * (1.0f - mix) + wet * mix;
            }

            // advance circular buffer pointer
            _bufPos = (_bufPos + 1) & (FFT_SIZE - 1);

            // process new FFT block when enough frames received
            _frameCounter++;
            if (_frameCounter >= FFT_SIZE / 2)
            {
                _frameCounter = 0;

                foreach (ch; 0..nch)
                {
                    // copy ordered FFT_SIZE samples into _fftBuf and apply Hann window
                    foreach (j; 0 .. FFT_SIZE)
                    {
                        // recency-based circular buffer position
                        int pos = (_bufPos - (FFT_SIZE - 1) + j) & (FFT_SIZE - 1);
                        // copy recent samples
                        _fftBuf[j] = Complex!float(_inBuf[ch][pos], 0.0f);
                        // apply Hann window
                        _fftBuf[j].re *= hannWindow(j, FFT_SIZE);
                    }

                    // FFT on _fftBuf
                    forwardFFT!float(_fftBuf[0 .. FFT_SIZE]);

                    // calculate low and high FFT bin
                    int lowBin = cast(int) (low * FFT_SIZE / _sampleRate + 0.5f);
                    lowBin = max(lowBin, 0);
                    int highBin = cast(int) (high * FFT_SIZE / _sampleRate + 0.5f);
                    highBin = min(highBin, FFT_SIZE/2);

                    // apply spectral displacement in-place
                    spectralDisplace(displacement, lowBin, highBin, inverse, ramp);

                    // inverse FFT on _fftBuf
                    inverseFFT!float(_fftBuf[0 .. FFT_SIZE]);

                    // accumulate FFT results
                    foreach (j; 0 .. FFT_SIZE)
                    {
                        int idx = (_bufPos - (FFT_SIZE - 1) + j) & (FFT_SIZE - 1);
                        _outBuf[ch][idx] += _fftBuf[j].re;
                    }
                }
            }
        }
    }

private:
    double _sampleRate = 44_100.0;
    int _frameCounter = 0;
    int _bufPos = 0;

    float[FFT_SIZE][2] _inBuf;
    float[FFT_SIZE][2] _outBuf;

    // buffers for FFT and spectralDisplace()
    Complex!float[FFT_SIZE] _fftBuf;
    Complex!float[FFT_SIZE] _fftScratch;

    pure @nogc float hannWindow(int n, int N)
    {
        import std.math : cos, PI;

        return (1.0f - cast(float) cos(2.0f * PI * n / (N - 1))) / 2.0f;
    }

    void spectralDisplace(float displacement,
                          int   lowBin,
                          int   highBin,
                          bool  inverse,
                          float ramp) nothrow @nogc
    {
        import std.math : sqrt, round, pow;
        import std.algorithm : clamp;

        const int binSpan = highBin - lowBin;
        if (binSpan <= 0) // skip invalid span
            return;

        // clear scratch buffer
        foreach (ref e; _fftScratch[0 .. FFT_SIZE])
            e = Complex!float(0, 0);

        foreach (k; lowBin .. highBin + 1)
        {
            // calculate amplitude
            const float re = _fftBuf[k].re;
            const float im = _fftBuf[k].im;
            const float amp = sqrt(re * re + im * im);
            
            // normalized shift mapping
            const float norm = clamp(amp / binSpan, 0.0f, 1.0f);
            // ramped shift mapping
            const float t = pow(1.0f - norm, ramp);
            // calculate integer bin shift
            int shift = cast(int) (displacement * binSpan * t + 0.5f);

            // apply inversion
            if (inverse)
                shift *= -1;

            // wrap shift into bin span range
            shift = ((shift % binSpan) + binSpan) % binSpan;

            // get new bin from bin shift
            const int newK = lowBin + (k - lowBin + shift) % binSpan;
            _fftScratch[newK] += _fftBuf[k]; // accumulate values
        }

        // copy new displaced values into _fftBuf
        _fftBuf[lowBin .. highBin + 1] = _fftScratch[lowBin .. highBin + 1];
    }
}