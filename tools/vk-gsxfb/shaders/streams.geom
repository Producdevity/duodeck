#version 450
layout(points) in;
layout(points, max_vertices = 3) out;
layout(location = 0) in float n[];
layout(location = 0, stream = 0, xfb_buffer = 0, xfb_offset = 0, xfb_stride = 16) out vec4 a;
layout(location = 1, stream = 1, xfb_buffer = 1, xfb_offset = 0, xfb_stride = 16) out vec4 b;
void main() {
    a = vec4(n[0], 100, 0, 1);
    gl_Position = vec4(0, 0, 0, 1);
    EmitStreamVertex(0);
    for (int k = 0; k < 2; k++) {
        b = vec4(n[0], 200 + k, 0, 1);
        EmitStreamVertex(1);
    }
}
