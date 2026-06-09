# Audio Plugin Artifacts

Monorepo of experimental audio plugins written in [D](https://dlang.org/) using [Dplug](https://github.com/AuburnSounds/Dplug/).

<b>Aliasing Decimator</b>  
Downsamples input source to target sample rate by blanking samples.

<b>Block Reverse</b>  
Reverses blocks of samples with adjustable block size.

<b>Spectral Warp</b>  
Remaps FFT bins based on exponential curve, with optional inversion.

<b>Spectral Displacer</b>  
Displaces FFT bins based on their amplitude, with wrap-around.

## Building

For setup see:  
https://github.com/AuburnSounds/Dplug/wiki/Getting-Started

In the target plugin directory run:  
```bash
dub build --config=FORMAT
```
Where `FORMAT` is one of: `VST3`, `AU`, `LV2`, `CLAP`, `FLP`
