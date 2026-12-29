uniform sampler2D tex;
uniform float tick;
uniform vec4 color1;
uniform vec4 color2;

float avg_intensity(vec4 pix) {
	return pix.a;
}

vec4 get_pixel(vec2 coords, float dx, float dy) {
	return texture2D(tex,coords + vec2(dx, dy));
}

// returns pixel color
float IsEdge(in vec2 coords){
	// Both legacy offsets use the width. The center sample cancels out.
	int width = textureSize(tex, 0).x;
	float d = 0.5 / max(float(width), 1.0);
	float p0 = avg_intensity(get_pixel(coords, -d, -d));
	float p1 = avg_intensity(get_pixel(coords, -d, 0.0));
	float p2 = avg_intensity(get_pixel(coords, -d, d));
	float p3 = avg_intensity(get_pixel(coords, 0.0, -d));
	float p5 = avg_intensity(get_pixel(coords, 0.0, d));
	float p6 = avg_intensity(get_pixel(coords, d, -d));
	float p7 = avg_intensity(get_pixel(coords, d, 0.0));
	float p8 = avg_intensity(get_pixel(coords, d, d));
	float delta = (abs(p1-p7) + abs(p5-p3) + abs(p0-p8) + abs(p2-p6)) * 0.25;
	return clamp(5.5*delta,0.0,1.0);
}

void main(void)
{
	float edg = IsEdge(gl_TexCoord[0].xy);
	vec4 color = mix(color1, color2, sin(edg + tick/1000 + gl_TexCoord[0].y));
	gl_FragColor = max(color, vec4(0.0));
	gl_FragColor.a = clamp(edg, 0.0, 1.0);
}
