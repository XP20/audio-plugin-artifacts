import dplug.client;
import dplug.core;

mixin(pluginEntryPoints!PluginClient);

// parameter definition
enum : int
{
    paramSampleRate = 0,
    paramMix = 1,
}

enum MIN_SAMPLE_RATE = 192;
enum DEF_SAMPLE_RATE = 24_000;
enum MAX_SAMPLE_RATE = 48_000;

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
        // sample rate is float to make use of logarithmic scale
        params ~= mallocNew!LogFloatParameter(paramSampleRate, "Sample Rate", "",
            MIN_SAMPLE_RATE, MAX_SAMPLE_RATE, DEF_SAMPLE_RATE);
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
        _sampleFactor = 0.0f;
    }

    override void processAudio(const(float*)[] inputs,
                               float*[]        outputs,
                               int             frames,
                               TimeInfo        info) nothrow @nogc
    {
        import std.math : round, abs;

        const float targetSampleRate = readParam!float(paramSampleRate);
        const float mix = readParam!float(paramMix);
        const int nch = cast(int) outputs.length;

        // ratio of samples to keep
        const float sampleRatio = targetSampleRate / cast(float) _sampleRate;

        foreach (i; 0 .. frames)
        {
            _sampleFactor += sampleRatio;
            const bool isSample = (_sampleFactor >= 1.0f);
            _sampleFactor %= 1.0f;

            foreach (ch; 0 .. nch)
            {
                const float dry = inputs[ch][i];
                const float wet = isSample ? dry : 0.0f; // decimate samples

                // apply dry/wet mix
                outputs[ch][i] = dry * (1.0f - mix) + wet * mix;
            }
        }
    }

private:
    double _sampleRate = 44_100.0;
    float _sampleFactor = 0;
}
