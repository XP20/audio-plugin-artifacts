import dplug.client;
import dplug.core;

mixin(pluginEntryPoints!PluginClient);

// parameter definition
enum : int
{
    paramBlockSize = 0,
    paramMix = 1,
}

enum MIN_BLOCK_SIZE = 2;
enum DEF_BLOCK_SIZE = 512;
enum MAX_BLOCK_SIZE = 8192;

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
        // block size is float to make use of logarithmic scale
        params ~= mallocNew!LogFloatParameter(paramBlockSize, "Block Size", "",
            MIN_BLOCK_SIZE, MAX_BLOCK_SIZE, DEF_BLOCK_SIZE);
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
        _pos = 0;
        _frameCounter = 0;

        // clear circular buffers
        foreach (ch; 0 .. 2)
            foreach (i; 0 .. MAX_BLOCK_SIZE)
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
        const int blockSize = cast(int) readParam!float(paramBlockSize);
        const float mix = readParam!float(paramMix);
        const int nch = cast(int) outputs.length;

        foreach (i; 0 .. frames)
        {
            // apply dry/wet mix
            foreach (ch; 0 .. nch)
            {
                const float dry = inputs[ch][i];
                const float wet = _outBuf[ch][_pos];
                _inBuf[ch][_pos] = dry;

                outputs[ch][i] = dry * (1.0f - mix) + wet * mix;
            }

            // advance circular buffer pointer
            _pos = (_pos + 1) & (MAX_BLOCK_SIZE - 1);

            // reverse block when enough frames received
            _frameCounter++;
            if (_frameCounter >= blockSize)
            {
                _frameCounter = 0;

                foreach (ch; 0 .. nch)
                    foreach (j; 0 .. blockSize)
                    {
                        // reverse block frames in circular buffer
                        const lPos = (_pos + j) % MAX_BLOCK_SIZE;
                        const rPos = (_pos + MAX_BLOCK_SIZE - j) % MAX_BLOCK_SIZE;
                        _outBuf[ch][lPos] = _inBuf[ch][rPos];
                    }
            }
        }
    }

private:
    int _pos = 0;
    int _frameCounter = 0;

    float[MAX_BLOCK_SIZE][2] _inBuf;
    float[MAX_BLOCK_SIZE][2] _outBuf;
}
