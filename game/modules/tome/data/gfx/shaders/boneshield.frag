uniform sampler2D tex;
uniform float tick;
uniform float chargesCount;
uniform float scrollingSpeed;
uniform float side;
uniform vec2 ellipsoidalFactor;
uniform float aadjust;
uniform float verticalIntensityAdjust;

vec4 Uberblend(vec4 col0, vec4 col1)
{
//  return vec4((1.0 - col0.a) * (col1.rgb) + col0.a * (col1.rgb * col1.a + col0.rgb * (1.0 - col1.a)), min(1.0, col0.a + col1.a));
//  return vec4((1.0 - col1.a) * (col0.rgb) + col1.a * (col1.rgb * col1.a + col0.rgb * (1.0 - col1.a)), min(1.0, col0.a + col1.a));
  return vec4(
    (1.0 - col0.a) * (1.0 - col1.a) * (col0.rgb * col0.a + col1.rgb * col1.a) / (col0.a + col1.a + 1e-2) +
    (1.0 - col0.a) * (0.0 + col1.a) * (col1.rgb) +
    (0.0 + col0.a) * (1.0 - col1.a) * (col0.rgb * (1.0 - col1.a) + col1.rgb * col1.a) +
    (0.0 + col0.a) * (0.0 + col1.a) * (col1.rgb),
    min(1.0, col0.a + col1.a));
}

// Keep each sample and depth in registers, including inactive lanes.
void spiral(float index, int count, float angle, float radius, out vec4 color, out float depth)
{
  color = vec4(0.0);
  depth = -2.0;
  if (index >= float(count)) return;
  float pi = 3.141592653;
  float stepIndex = index / max(clamp(chargesCount, 0.0, 10.0), 1.0);
  float phase = angle + 2.0 * 3.1415 * stepIndex;
  depth = sin(phase);
  vec2 uv = vec2((angle + stepIndex * 2.0 * pi - tick * scrollingSpeed) / (2.0 * pi),
                 clamp(0.5 + radius - 0.3 + 0.1 * cos(phase), 0.0, 1.0));
  color = texture2D(tex, uv);
  color.rgb *= clamp((1.0 - depth) * 0.5, 0.0, 1.0) * 0.7 + 0.3;
}

void compareSwap(inout vec4 a, inout float da, inout vec4 b, inout float db)
{
  if (da < db)
  {
    vec4 color = a;
    float depth = da;
    a = b;
    da = db;
    b = color;
    db = depth;
  }
}

void main(void)
{
	vec2 pos = (vec2(0.5, 0.5) - gl_TexCoord[0].xy) * ellipsoidalFactor;
	if((side == 1.0) && (pos.y > 0.0))
	{
		gl_FragColor = vec4(0.0, 0.0, 0.0, 0.0);
		return;
	}else
	if((side == 2.0) && (pos.y <= 0.0))
	{
		gl_FragColor = vec4(0.0, 0.0, 0.0, 0.0);
		return;
	}
  float radius = length(pos);
  float angle = radius > 1e-5 ? atan(pos.y, pos.x) : 0.0;
  int count = int(clamp(chargesCount, 0.0, 10.0));
  vec4 c0; float d0;
  vec4 c1; float d1;
  vec4 c2; float d2;
  vec4 c3; float d3;
  vec4 c4; float d4;
  vec4 c5; float d5;
  vec4 c6; float d6;
  vec4 c7; float d7;
  vec4 c8; float d8;
  vec4 c9; float d9;
  spiral(0.0, count, angle, radius, c0, d0);
  spiral(1.0, count, angle, radius, c1, d1);
  spiral(2.0, count, angle, radius, c2, d2);
  spiral(3.0, count, angle, radius, c3, d3);
  spiral(4.0, count, angle, radius, c4, d4);
  spiral(5.0, count, angle, radius, c5, d5);
  spiral(6.0, count, angle, radius, c6, d6);
  spiral(7.0, count, angle, radius, c7, d7);
  spiral(8.0, count, angle, radius, c8, d8);
  spiral(9.0, count, angle, radius, c9, d9);

  // Fixed descending sorting network avoids indirect local storage on Adreno.
  compareSwap(c0, d0, c1, d1);
  compareSwap(c2, d2, c3, d3);
  compareSwap(c0, d0, c2, d2);
  compareSwap(c1, d1, c3, d3);
  compareSwap(c1, d1, c2, d2);
  compareSwap(c4, d4, c5, d5);
  compareSwap(c6, d6, c7, d7);
  compareSwap(c4, d4, c6, d6);
  compareSwap(c5, d5, c7, d7);
  compareSwap(c5, d5, c6, d6);
  compareSwap(c0, d0, c4, d4);
  compareSwap(c2, d2, c6, d6);
  compareSwap(c2, d2, c4, d4);
  compareSwap(c1, d1, c5, d5);
  compareSwap(c3, d3, c7, d7);
  compareSwap(c3, d3, c5, d5);
  compareSwap(c1, d1, c2, d2);
  compareSwap(c3, d3, c4, d4);
  compareSwap(c5, d5, c6, d6);
  compareSwap(c8, d8, c9, d9);
  compareSwap(c0, d0, c8, d8);
  compareSwap(c4, d4, c8, d8);
  compareSwap(c2, d2, c4, d4);
  compareSwap(c6, d6, c8, d8);
  compareSwap(c1, d1, c9, d9);
  compareSwap(c5, d5, c9, d9);
  compareSwap(c3, d3, c5, d5);
  compareSwap(c7, d7, c9, d9);
  compareSwap(c1, d1, c2, d2);
  compareSwap(c3, d3, c4, d4);
  compareSwap(c5, d5, c6, d6);
  compareSwap(c7, d7, c8, d8);

  vec4 resultColor = vec4(0.0);
  if (count > 0) resultColor = Uberblend(resultColor, c0);
  if (count > 1) resultColor = Uberblend(resultColor, c1);
  if (count > 2) resultColor = Uberblend(resultColor, c2);
  if (count > 3) resultColor = Uberblend(resultColor, c3);
  if (count > 4) resultColor = Uberblend(resultColor, c4);
  if (count > 5) resultColor = Uberblend(resultColor, c5);
  if (count > 6) resultColor = Uberblend(resultColor, c6);
  if (count > 7) resultColor = Uberblend(resultColor, c7);
  if (count > 8) resultColor = Uberblend(resultColor, c8);
  if (count > 9) resultColor = Uberblend(resultColor, c9);
  gl_FragColor = clamp(resultColor * gl_Color, 0.0, 1.0);
}
