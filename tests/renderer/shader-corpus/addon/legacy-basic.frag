#ifdef ADDON_TINT
uniform vec4 tint;
#else
uniform vec4 tint;
#endif
uniform sampler2D tex;

void main(void)
{
	gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * tint * gl_Color;
}
