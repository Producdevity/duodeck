#version 450
layout(points) in;
layout(triangle_strip, max_vertices = 4) out;
layout(location = 0) out vec4 col;
const vec3 c[4] = vec3[](vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1), vec3(1, 1, 0));
void main() {
    for (int i = 0; i < 4; i++) {
        gl_Position = gl_in[0].gl_Position + vec4((i & 1) != 0 ? 0.25 : -0.25, (i & 2) != 0 ? 0.25 : -0.25, 0, 0);
        col = vec4(c[gl_PrimitiveIDIn], 1);
        EmitVertex();
    }
    EndPrimitive();
}
