/*
 * Glue layer between PhysicsFS and SDL3's SDL_IOStream abstraction.
 * Based on Ryan C. Gordon's public-domain physfsrwops.
 */

#ifndef _INCLUDE_PHYSFSRWOPS_H_
#define _INCLUDE_PHYSFSRWOPS_H_

#include "physfs.h"
#include "tSDL.h"

#ifdef __cplusplus
extern "C" {
#endif

__EXPORT__ SDL_IOStream *PHYSFSRWOPS_openRead(const char *fname);
__EXPORT__ SDL_IOStream *PHYSFSRWOPS_openWrite(const char *fname);
__EXPORT__ SDL_IOStream *PHYSFSRWOPS_openAppend(const char *fname);
__EXPORT__ SDL_IOStream *PHYSFSRWOPS_makeRWops(PHYSFS_File *handle);

#ifdef __cplusplus
}
#endif

#endif /* include-once blocker */
