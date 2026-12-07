shader_type canvas_item;
render_mode unshaded;

uniform float flash : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec3 idle = vec3(0.20, 0.78, 0.81);
	vec3 active = vec3(1.0, 0.65, 0.19);
	COLOR.rgb *= mix(idle, active, clamp(flash, 0.0, 1.0));
}
