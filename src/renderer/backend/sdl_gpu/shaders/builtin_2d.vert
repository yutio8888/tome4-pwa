#version 450

layout(location = 0) in vec3 in_position;
layout(location = 1) in vec4 in_color;
layout(location = 2) in vec2 in_uv;

layout(set = 1, binding = 0, std140) uniform DrawUniforms {
    mat4 u_mvp;
    vec4 u_uv_xform; /* xy = uv_scale, zw = uv_bias */
};

layout(location = 0) out vec4 v_color;
layout(location = 1) out vec2 v_uv;

void main() {
    gl_Position = u_mvp * vec4(in_position, 1.0);
    v_color = in_color;
    v_uv = in_uv * u_uv_xform.xy + u_uv_xform.zw;
}
