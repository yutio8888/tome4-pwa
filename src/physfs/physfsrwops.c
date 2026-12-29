/*
 * Glue layer between PhysicsFS and SDL3's SDL_IOStream abstraction.
 * Based on Ryan C. Gordon's public-domain physfsrwops.
 */

#include <limits.h>
#include "physfsrwops.h"

static Sint64 SDLCALL physfsio_size(void *userdata)
{
    PHYSFS_File *handle = (PHYSFS_File *)userdata;
    return (Sint64)PHYSFS_fileLength(handle);
}

static Sint64 SDLCALL physfsio_seek(void *userdata, Sint64 offset, SDL_IOWhence whence)
{
    PHYSFS_File *handle = (PHYSFS_File *)userdata;
    Sint64 pos = 0;

    if (whence == SDL_IO_SEEK_SET) {
        pos = offset;
    } else if (whence == SDL_IO_SEEK_CUR) {
        PHYSFS_sint64 current = PHYSFS_tell(handle);
        if (current == -1) {
            SDL_SetError("Can't find position in file: %s", PHYSFS_getLastError());
            return -1;
        }
        pos = (Sint64)current;
        if (offset == 0) return pos;
        pos += offset;
    } else if (whence == SDL_IO_SEEK_END) {
        PHYSFS_sint64 len = PHYSFS_fileLength(handle);
        if (len == -1) {
            SDL_SetError("Can't find end of file: %s", PHYSFS_getLastError());
            return -1;
        }
        pos = (Sint64)len + offset;
    } else {
        SDL_SetError("Invalid 'whence' parameter.");
        return -1;
    }

    if (pos < 0) {
        SDL_SetError("Attempt to seek past start of file.");
        return -1;
    }

    if (!PHYSFS_seek(handle, (PHYSFS_uint64)pos)) {
        SDL_SetError("PhysicsFS error: %s", PHYSFS_getLastError());
        return -1;
    }

    return pos;
}

static size_t SDLCALL physfsio_read(void *userdata, void *ptr, size_t size, SDL_IOStatus *status)
{
    PHYSFS_File *handle = (PHYSFS_File *)userdata;
    PHYSFS_uint32 chunk = (size > (size_t)UINT_MAX) ? (PHYSFS_uint32)UINT_MAX : (PHYSFS_uint32)size;
    PHYSFS_sint64 rc = PHYSFS_read(handle, ptr, 1, chunk);
    if (rc < 0) {
        SDL_SetError("PhysicsFS error: %s", PHYSFS_getLastError());
        *status = SDL_IO_STATUS_ERROR;
        return 0;
    }
    if ((size_t)rc < size) {
        if (PHYSFS_eof(handle)) {
            *status = SDL_IO_STATUS_EOF;
        } else {
            SDL_SetError("PhysicsFS error: %s", PHYSFS_getLastError());
            *status = SDL_IO_STATUS_ERROR;
        }
    }
    return (size_t)rc;
}

static size_t SDLCALL physfsio_write(void *userdata, const void *ptr, size_t size, SDL_IOStatus *status)
{
    PHYSFS_File *handle = (PHYSFS_File *)userdata;
    PHYSFS_uint32 chunk = (size > (size_t)UINT_MAX) ? (PHYSFS_uint32)UINT_MAX : (PHYSFS_uint32)size;
    PHYSFS_sint64 rc = PHYSFS_write(handle, ptr, 1, chunk);
    if (rc < 0) {
        SDL_SetError("PhysicsFS error: %s", PHYSFS_getLastError());
        *status = SDL_IO_STATUS_ERROR;
        return 0;
    }
    if ((size_t)rc < size) {
        SDL_SetError("PhysicsFS error: %s", PHYSFS_getLastError());
        *status = SDL_IO_STATUS_ERROR;
    }
    return (size_t)rc;
}

static bool SDLCALL physfsio_close(void *userdata)
{
    PHYSFS_File *handle = (PHYSFS_File *)userdata;
    if (!PHYSFS_close(handle)) {
        SDL_SetError("PhysicsFS error: %s", PHYSFS_getLastError());
        return false;
    }
    return true;
}

static SDL_IOStream *create_iostream(PHYSFS_File *handle)
{
    SDL_IOStreamInterface iface;

    if (handle == NULL) {
        SDL_SetError("PhysicsFS error: %s", PHYSFS_getLastError());
        return NULL;
    }

    SDL_INIT_INTERFACE(&iface);
    iface.size = physfsio_size;
    iface.seek = physfsio_seek;
    iface.read = physfsio_read;
    iface.write = physfsio_write;
    iface.close = physfsio_close;

    SDL_IOStream *stream = SDL_OpenIO(&iface, handle);
    if (!stream) {
        PHYSFS_close(handle);
    }
    return stream;
}

SDL_IOStream *PHYSFSRWOPS_makeRWops(PHYSFS_File *handle)
{
    if (handle == NULL) {
        SDL_SetError("NULL pointer passed to PHYSFSRWOPS_makeRWops().");
        return NULL;
    }
    return create_iostream(handle);
}

SDL_IOStream *PHYSFSRWOPS_openRead(const char *fname)
{
    return create_iostream(PHYSFS_openRead(fname));
}

SDL_IOStream *PHYSFSRWOPS_openWrite(const char *fname)
{
    return create_iostream(PHYSFS_openWrite(fname));
}

SDL_IOStream *PHYSFSRWOPS_openAppend(const char *fname)
{
    return create_iostream(PHYSFS_openAppend(fname));
}
