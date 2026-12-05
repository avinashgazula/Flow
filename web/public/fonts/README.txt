Marquee's typefaces (DESIGN.md). All are under the SIL Open Font License 1.1; each licence sits here.
The font files themselves are not in this folder: they come from the @fontsource packages in package.json,
and Vite copies the woff2 files that src/styles/fonts.css names (latin and latin-ext) into the build with hashed names.

Marquee is set in San Francisco on Apple devices, which ships nothing, and in Mona Sans everywhere else, with Monaspace
Neon for codes. Inter, Geist and Manrope are the other typefaces Settings > Appearance offers. They are variable fonts, and the browser
downloads one only when the page is set in it.

OFL-Mona-Sans.txt            Mona Sans, variable weight           @fontsource-variable/mona-sans
OFL-Monaspace-Neon.txt       Monaspace Neon 400, 600              @fontsource/monaspace-neon
OFL-Geist.txt                Geist, variable weight               @fontsource-variable/geist
OFL-Inter.txt                Inter, variable weight               @fontsource-variable/inter
OFL-Manrope.txt              Manrope, variable weight             @fontsource-variable/manrope
