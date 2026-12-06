shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never;

uniform sampler3D field : filter_linear, repeat_disable;
uniform float threshold = 0.50;
uniform float strength = 0.58;
uniform bool clipping = false;
uniform float clip_limit = 0.0;
varying vec3 cube_point;
varying vec3 world_point;
varying vec3 world_center;
varying vec3 eye_local;

void vertex() {
	cube_point = VERTEX;
	world_point = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz;
	world_center = MODEL_MATRIX[3].xyz;
	eye_local = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD,1.0)).xyz;
}

void fragment() {
	vec3 ray = normalize(cube_point-eye_local);
	vec3 half_size = vec3(0.455,0.455,0.570);
	vec3 safe_ray = mix(vec3(0.00001), ray, greaterThan(abs(ray),vec3(0.00001)));
	vec3 t_a = (-half_size-cube_point)/safe_ray;
	vec3 t_b = (half_size-cube_point)/safe_ray;
	vec3 exits=max(t_a,t_b);
	float far_t = min(exits.x,min(exits.y,exits.z));
	float step_length=max(0.001,far_t/96.0);
	vec4 accum=vec4(0.0);
	for(int s=0;s<96;s++){
		float distance=(float(s)+0.5)*step_length;
		if(distance>=far_t || accum.a>=0.98){break;}
		vec3 q=cube_point+distance*ray;
		if(clipping && -(world_center.z+q.z)>clip_limit){continue;}
		vec3 uv = vec3(q.x/0.91,-q.z/1.14,q.y/0.91)+vec3(0.5);
		float density = texture(field,uv).r;
		float local_alpha = smoothstep(max(0.0,threshold-0.012),min(1.001,threshold+0.028),density)
			* density * strength * 0.22;
		vec3 color = mix(vec3(0.17,0.75,0.96),vec3(1.0,0.69,0.35),density*density);
		accum.rgb += (1.0-accum.a)*color*local_alpha;
		accum.a += (1.0-accum.a)*local_alpha;
	}
	if(accum.a<0.005){discard;}
	ALBEDO=accum.rgb/max(accum.a,0.005);
	ALPHA=accum.a;
}


