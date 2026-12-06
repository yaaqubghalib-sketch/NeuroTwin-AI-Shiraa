shader_type spatial;
render_mode cull_back, depth_draw_opaque;

uniform vec4 tint : source_color = vec4(0.35, 0.71, 0.83, 1.0);
uniform bool clip_enabled = false;
uniform vec4 clip_plane = vec4(0.0, 0.0, 1.0, 0.0);
uniform float rim = 0.18;
varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (clip_enabled && dot(clip_plane.xyz, world_position) > clip_plane.w) {
		discard;
	}
	float f = pow(1.0-max(dot(normalize(NORMAL),normalize(VIEW)),0.0),3.0);
	ALBEDO = tint.rgb;
	ROUGHNESS = 0.63;
	SPECULAR = 0.34;
	EMISSION = tint.rgb * (0.10 + f * rim);
	ALPHA = min(tint.a * (1.0 + f * 0.5),1.0);
}

