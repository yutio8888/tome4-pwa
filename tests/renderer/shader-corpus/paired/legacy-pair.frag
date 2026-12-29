varying vec2 pulse;
uniform sampler2D tex;
uniform vec4 tint;

void main(void)
{
	gl_FragColor = texture2D(tex, pulse) * tint;
}
