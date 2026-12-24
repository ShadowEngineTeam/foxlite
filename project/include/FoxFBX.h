#pragma once

// Called for the other files that a model needs, it has to use foxfbx_setFile() if they exist
typedef void (*FoxFBXOpen)(const char *path, void *file);
void foxfbx_setFile(void *file, const unsigned char *data, int size);

// Converts an FBX or OBJ file to a binary glTF. Returns its size, or 0 and an error in foxfbx_getError()
int foxfbx_convert(const unsigned char *data, int size, const char *name, FoxFBXOpen open);
// Copies the last converted file and frees it
void foxfbx_read(unsigned char *output);
const char *foxfbx_getError();
