Marquee's typefaces (DESIGN.md). All are under the SIL Open Font License 1.1; each licence sits here.
The font files themselves are not in this folder: they come from the @fontsource packages in package.json, and
Ioskeley Mono from src/assets/fonts. Vite copies the woff2 files that src/styles/fonts.css names into the build with
hashed names.

Marquee is set in Instrument Sans on every device, with Ioskeley
Mono for codes and the Mono choice. Inter, Geist and Manrope are the other typefaces Settings > Appearance offers. They are variable fonts, and the browser
downloads one only when the page is set in it.

OFL-Instrument-Sans.txt      Instrument Sans, variable weight     @fontsource-variable/instrument-sans
OFL-Ioskeley-Mono.txt        Ioskeley Mono 400, 500, 600, 700     src/assets/fonts
OFL-Geist.txt                Geist, variable weight               @fontsource-variable/geist
OFL-Inter.txt                Inter, variable weight               @fontsource-variable/inter
OFL-Manrope.txt              Manrope, variable weight             @fontsource-variable/manrope
