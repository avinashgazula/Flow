Marquee's typefaces (DESIGN.md). All are under the SIL Open Font License 1.1; each licence sits here.
The font files themselves are not in this folder: they come from the @fontsource packages in package.json, and
Ioskeley Mono from src/assets/fonts. Vite copies the woff2 files that src/styles/fonts.css names into the build with
hashed names.

Marquee is set in Instrument Sans on every device, with Ioskeley
Mono for codes and the Mono choice. Inter, Geist, Manrope and ten more (Archivo, Onest, Host Grotesk, TikTok Sans, Atkinson Hyperlegible Next, Special Gothic,
Mona Sans, Familjen Grotesk, Schibsted Grotesk, Zalando Sans) are the other typefaces Settings > Appearance offers, for text and
for titles. They are variable fonts, and the browser downloads one only when the page is set in it. Schibsted Grotesk
loads from src/assets/fonts, where scripts/build-fonts.py keeps its tabular figures to the digits. Mona Sans and Zalando
Sans reserve their names under the licence, so they are served exactly as published.

OFL-Instrument-Sans.txt      Instrument Sans, variable weight     @fontsource-variable/instrument-sans
OFL-Ioskeley-Mono.txt        Ioskeley Mono 400, 500, 600, 700     src/assets/fonts
OFL-Geist.txt                Geist, variable weight               @fontsource-variable/geist
OFL-Inter.txt                Inter, variable weight               @fontsource-variable/inter
OFL-Manrope.txt              Manrope, variable weight             @fontsource-variable/manrope
OFL-Archivo.txt              Archivo, variable weight             @fontsource-variable/archivo
OFL-Onest.txt                Onest, variable weight               @fontsource-variable/onest
OFL-Host-Grotesk.txt         Host Grotesk, variable weight        @fontsource-variable/host-grotesk
OFL-TikTok-Sans.txt          TikTok Sans, variable weight         @fontsource-variable/tiktok-sans
OFL-Atkinson-Hyperlegible-Next.txt  Atkinson Hyperlegible Next    @fontsource-variable/atkinson-hyperlegible-next
OFL-Special-Gothic.txt       Special Gothic, variable weight      @fontsource-variable/special-gothic
OFL-Mona-Sans.txt            Mona Sans, variable weight           @fontsource-variable/mona-sans
OFL-Familjen-Grotesk.txt     Familjen Grotesk, variable weight    @fontsource-variable/familjen-grotesk
OFL-Schibsted-Grotesk.txt    Schibsted Grotesk, variable weight   src/assets/fonts (from @fontsource-variable/schibsted-grotesk)
OFL-Zalando-Sans.txt         Zalando Sans, variable weight        @fontsource-variable/zalando-sans
