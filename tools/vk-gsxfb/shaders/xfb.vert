#version 450
layout(location = 0, xfb_buffer = 0, xfb_offset = 0, xfb_stride = 16) out vec4 v;
void main() {
    v = vec4(gl_VertexIndex, gl_VertexIndex * 2 + 0.5, gl_InstanceIndex, 7);
    gl_Position = vec4(0, 0, 0, 1);
    gl_PointSize = 1.0;
}
