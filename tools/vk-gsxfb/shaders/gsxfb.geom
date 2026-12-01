#version 450
layout(points) in;
layout(triangle_strip, max_vertices = 4) out;
layout(location = 0) in float n[];
layout(location = 0, xfb_buffer = 0, xfb_offset = 0, xfb_stride = 16) out vec4 v;
void main() {
    for (int k = 0; k < 4; k++) {
        v = vec4(n[0], k, 0, 1);
        gl_Position = vec4(k & 1, k >> 1, 0, 1);
        EmitVertex();
    }
    EndPrimitive();
}
