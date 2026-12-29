varying vec2 pulse;
uniform float offset;

void main(void)
{
	pulse = gl_MultiTexCoord0.xy;
	gl_Position = gl_ModelViewProjectionMatrix *
		(gl_Vertex + vec4(offset, 0.0, 0.0, 0.0));
}
