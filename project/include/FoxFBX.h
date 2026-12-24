#pragma once

// Converts an FBX or OBJ file to a binary glTF. Returns its size, or 0 and an error in foxfbx_getError()
int foxfbx_convert(const unsigned char *data, int size);
// Copies the last converted file and frees it
void foxfbx_read(unsigned char *output);
const char *foxfbx_getError();
