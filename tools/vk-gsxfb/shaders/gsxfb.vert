#version 450
layout(location = 0) out float n;
void main() { n = gl_VertexIndex; gl_Position = vec4(0, 0, 0, 1); }
