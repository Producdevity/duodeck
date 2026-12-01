#version 450
const vec2 p[4] = vec2[](vec2(-0.5, -0.5), vec2(0.5, -0.5), vec2(-0.5, 0.5), vec2(0.5, 0.5));
void main() { gl_Position = vec4(p[gl_VertexIndex], 0, 1); gl_PointSize = 1.0; }
