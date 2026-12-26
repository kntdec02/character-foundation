// Safe runtime surface concealment for components that share a mesh (Body
// surfaces: skin, face, nose dot, eye shadow, iris, eye highlights). Discards
// every fragment, so color, depth and shadows are skipped, while the original
// ArrayMesh, skin bindings, blend shapes, skeleton and material resources stay
// intact. This hides a surface only; it never fabricates underlying geometry.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled, fog_disabled;
void fragment() {
	discard;
}
