// Draws the back of a model, bigger
uniform float outlineSize;

void vertex(inout FoxVertex v) {
#ifndef SHADOW_PASS
	v.position += v.normal * outlineSize;
#endif
}
