uniform sampler2D tex;
uniform float tick;
uniform float tick_start;
uniform vec3 color;
uniform float time_factor;

uniform float noup;

uniform vec2 ellipsoidalFactor; // A scale of (1, 1) produces a circle.
vec4 Uberblend(vec4 accumulated, vec4 layer)
{
  // The bias also covers the case where both layers are transparent.
  return vec4(
    (1.0 - accumulated.a) * (1.0 - layer.a) * (accumulated.rgb * accumulated.a + layer.rgb * layer.a) / (accumulated.a + layer.a + 1e-2) +
    (1.0 - accumulated.a) * (0.0 + layer.a) * (layer.rgb) +
    (0.0 + accumulated.a) * (1.0 - layer.a) * (accumulated.rgb * (1.0 - layer.a) + layer.rgb * layer.a) +
    (0.0 + accumulated.a) * (0.0 + layer.a) * (layer.rgb),
    min(1.0, accumulated.a + layer.a));
}

// Keep each layer in a separate color/depth pair for mobile Vulkan drivers.
void bladeRing(float animationTime, vec2 position, int ringIndex, out vec4 ringColor, out float depth)
{
  float n = float(ringIndex + 1);
  vec3 ringAxis = vec3(sin(n), sin(n * 2.0), sin(n * 3.0));
  ringAxis = normalize(ringAxis);

  // For n = 1..8, abs(ringAxis.z) > 0.11 and the tangent length exceeds 0.68.
  vec3 rayOrigin = vec3(position, -5.0);
  vec3 rayDirection = vec3(0.0, 0.0, 1.0);

  // Retain the second normalization for the plane calculation. Tiny
  // changes near the center can reverse the depth sign used by noup.
  vec3 planeNormal = ringAxis * inversesqrt(dot(ringAxis, ringAxis));
  vec3 intersection = rayOrigin + rayDirection * dot(-rayOrigin, planeNormal)
                    / dot(planeNormal, rayDirection);

  vec3 firstTangent = cross(ringAxis, vec3(0.0, 1.0, 0.0));
  firstTangent /= length(firstTangent);
  vec3 secondTangent = cross(firstTangent, ringAxis);
  vec2 planarPoint = vec2(dot(intersection, firstTangent),
                          dot(intersection, secondTangent));

  float ringTime = animationTime + float(ringIndex) * 10.1;
  float rotationAngle = -ringTime * 30.0 + sin(ringTime * 20.0) * 0.5;
  vec2 rotatedPoint;
  rotatedPoint.x = planarPoint.x * cos(rotationAngle) - planarPoint.y * sin(rotationAngle);
  rotatedPoint.y = planarPoint.x * sin(rotationAngle) + planarPoint.y * cos(rotationAngle);

  // Sample before the per-fragment mask so implicit derivatives are defined.
  vec4 airColor = texture2D(tex, rotatedPoint + vec2(0.5));
  bool intersectsBlade = length(rotatedPoint) < 0.5 && rotatedPoint.x < 0.0;

  depth = intersectsBlade ? intersection.z : 10.0;
  ringColor = intersectsBlade ? airColor : vec4(0.0);
}

// Mask color only. Even a hidden layer keeps its original sort position.
void shadeRing(inout vec4 ringColor, float depth)
{
  if ((depth < 0.0 && noup == 2.0) || (depth > 0.0 && noup == 1.0))
    ringColor = vec4(0.0);
  ringColor.rgb *= clamp((0.5 - depth) * 2.0 - 0.5, 0.0, 1.0);
}

// A strict comparison keeps equal keys in place within each comparator.
void compareSwap(inout vec4 firstColor, inout float firstDepth, inout vec4 secondColor, inout float secondDepth)
{
  if (firstDepth < secondDepth)
  {
    vec4 savedColor = firstColor;
    float savedDepth = firstDepth;
    firstColor = secondColor;
    firstDepth = secondDepth;
    secondColor = savedColor;
    secondDepth = savedDepth;
  }
}

void main(void)
{
  vec2 radius = (gl_TexCoord[0].xy - vec2(0.5)) * ellipsoidalFactor;

  // Use the effect default if a caller supplies a zero divisor.
  float animationTime = tick / (time_factor == 0.0 ? 4000.0 : time_factor);

  vec4 c0; float d0;
  vec4 c1; float d1;
  vec4 c2; float d2;
  vec4 c3; float d3;
  vec4 c4; float d4;
  vec4 c5; float d5;
  vec4 c6; float d6;
  vec4 c7; float d7;

  bladeRing(animationTime, radius, 0, c0, d0);
  bladeRing(animationTime, radius, 1, c1, d1);
  bladeRing(animationTime, radius, 2, c2, d2);
  bladeRing(animationTime, radius, 3, c3, d3);
  bladeRing(animationTime, radius, 4, c4, d4);
  bladeRing(animationTime, radius, 5, c5, d5);
  bladeRing(animationTime, radius, 6, c6, d6);
  bladeRing(animationTime, radius, 7, c7, d7);

  shadeRing(c0, d0);
  shadeRing(c1, d1);
  shadeRing(c2, d2);
  shadeRing(c3, d3);
  shadeRing(c4, d4);
  shadeRing(c5, d5);
  shadeRing(c6, d6);
  shadeRing(c7, d7);

  // Descending odd-even merge network, 19 comparisons in six stages.
  // Use fixed pairs throughout. Indirect loads and stores of local
  // structs in the old nested loops prevented pipeline creation on Adreno.
  //
  // First sort adjacent pairs, then merge them into two sorted halves.
  compareSwap(c0, d0, c1, d1);
  compareSwap(c2, d2, c3, d3);
  compareSwap(c4, d4, c5, d5);
  compareSwap(c6, d6, c7, d7);

  compareSwap(c0, d0, c2, d2);
  compareSwap(c1, d1, c3, d3);
  compareSwap(c4, d4, c6, d6);
  compareSwap(c5, d5, c7, d7);

  compareSwap(c1, d1, c2, d2);
  compareSwap(c5, d5, c6, d6);

  // Start the eight-way merge with the outer pairs.
  compareSwap(c0, d0, c4, d4);
  compareSwap(c3, d3, c7, d7);

  compareSwap(c1, d1, c5, d5);
  compareSwap(c2, d2, c6, d6);

  compareSwap(c2, d2, c4, d4);
  compareSwap(c3, d3, c5, d5);

  compareSwap(c1, d1, c2, d2);
  compareSwap(c3, d3, c4, d4);
  compareSwap(c5, d5, c6, d6);

  // Uberblend is order dependent. Keep all eight calls, including
  // transparent misses at depth 10, and clamp only after the last one.
  vec4 resultColor = vec4(0.0);
  resultColor = Uberblend(resultColor, c0);
  resultColor = Uberblend(resultColor, c1);
  resultColor = Uberblend(resultColor, c2);
  resultColor = Uberblend(resultColor, c3);
  resultColor = Uberblend(resultColor, c4);
  resultColor = Uberblend(resultColor, c5);
  resultColor = Uberblend(resultColor, c6);
  resultColor = Uberblend(resultColor, c7);

  resultColor = clamp(resultColor, 0.0, 1.0);
  resultColor.a *= gl_Color.a;
  gl_FragColor = resultColor;
}
