shader_type spatial;
render_mode cull_back, depth_draw_opaque;

uniform vec4 tint : source_color = vec4(0.95, 0.45, 0.42, 1.0);
uniform bool clip_enabled = false;
uniform vec4 clip_plane = vec4(0.0, 0.0, -1.0, 0.0);
varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (clip_enabled && dot(clip_plane.xyz, world_position) > clip_plane.w) {
		discard;
	}
	ALBEDO = tint.rgb;
	ROUGHNESS = 0.55;
	SPECULAR = 0.25;
	EMISSION = tint.rgb * 0.085;
}


