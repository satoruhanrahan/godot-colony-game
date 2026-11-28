shader_type canvas_item;

// A 1 px outline round the opaque part of a sprite (the current pickup target, and every marked tree, boulder and blueprint). Works in the Compatibility renderer.
// ONLY the outline's own pixels are written: everything else is left as the engine made it (the picture times the node's modulate / self_modulate), so a see-through blueprint stays
// see-through when it is marked, and a pier's drawn planks keep their colours.
uniform vec4 outline_color : source_color = vec4(1.0, 0.93, 0.55, 1.0);

void fragment() {
	float own = texture(TEXTURE, UV).a;
	vec2 ps = TEXTURE_PIXEL_SIZE;
	float around = 0.0;
	around = max(around, texture(TEXTURE, UV + vec2(ps.x, 0.0)).a);
	around = max(around, texture(TEXTURE, UV - vec2(ps.x, 0.0)).a);
	around = max(around, texture(TEXTURE, UV + vec2(0.0, ps.y)).a);
	around = max(around, texture(TEXTURE, UV - vec2(0.0, ps.y)).a);
	if (own < 0.1 && around > 0.1) {
		COLOR = outline_color;
	}
}
