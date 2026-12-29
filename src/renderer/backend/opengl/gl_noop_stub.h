/*
 * Transitional compile-time OpenGL/GLU/GLEW stub for SDL_GPU-only builds
 * (TE4_RENDERER_HAS_NATIVE_GL == 0, e.g. Android arm64-v8a where desktop
 * <GL/gl.h> and <GL/glu.h> do not exist).
 *
 * Every runtime legacy OpenGL call across src/ is already guarded behind
 * renderer_has_native_gl() (R18-e), which returns FALSE in no-GL builds so
 * the optimizer eliminates all guarded branches.  Constants retain their true
 * OpenGL numeric values so non-GL enum comparisons (e.g. GL_BGRA vs GL_RGBA)
 * preserve identical semantics.  If an unguarded call is ever reached at
 * runtime, it fails loudly via abort().
 */
#ifndef TE4_RENDERER_GL_NOOP_STUB_H
#define TE4_RENDERER_GL_NOOP_STUB_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#ifndef GLAPI
#define GLAPI
#endif
#ifndef APIENTRY
#define APIENTRY
#endif

typedef unsigned int GLenum;
typedef unsigned char GLboolean;
typedef unsigned int GLbitfield;
typedef signed char GLbyte;
typedef short GLshort;
typedef int GLint;
typedef int GLsizei;
typedef unsigned char GLubyte;
typedef unsigned short GLushort;
typedef unsigned int GLuint;
typedef float GLfloat;
typedef float GLclampf;
typedef double GLdouble;
typedef double GLclampd;
typedef void GLvoid;
typedef char GLchar;
typedef char GLcharARB;
typedef unsigned int GLhandleARB;
typedef ptrdiff_t GLintptr;
typedef ptrdiff_t GLsizeiptr;

typedef struct GLUquadric GLUquadric;
typedef GLUquadric GLUquadricObj;

/* Exact OpenGL numeric constant values. */
#define GL_FALSE 0x0u
#define GL_TRUE 0x1u
#define GL_NO_ERROR 0x0u
#define GL_ONE 0x1u
#define GL_TRIANGLES 0x4u
#define GL_TRIANGLE_FAN 0x6u
#define GL_QUADS 0x7u
#define GL_DEPTH_BUFFER_BIT 0x100u
#define GL_LEQUAL 0x203u
#define GL_SRC_ALPHA 0x302u
#define GL_ONE_MINUS_SRC_ALPHA 0x303u
#define GL_STENCIL_BUFFER_BIT 0x400u
#define GL_VIEWPORT_BIT 0x800u
#define GL_DEPTH_TEST 0xB71u
#define GL_BLEND 0xBE2u
#define GL_SCISSOR_TEST 0xC11u
#define GL_UNPACK_ALIGNMENT 0xCF5u
#define GL_PACK_ALIGNMENT 0xD05u
#define GL_MAX_TEXTURE_SIZE 0xD33u
#define GL_TEXTURE_2D 0xDE1u
#define GL_TEXTURE_WIDTH 0x1000u
#define GL_TEXTURE_HEIGHT 0x1001u
#define GL_SHORT 0x1402u
#define GL_UNSIGNED_BYTE 0x1401u
#define GL_FLOAT 0x1406u
#define GL_MODELVIEW 0x1700u
#define GL_PROJECTION 0x1701u
#define GL_ALPHA 0x1906u
#define GL_RGB 0x1907u
#define GL_RGBA 0x1908u
#define GL_LUMINANCE 0x1909u
#define GL_LUMINANCE_ALPHA 0x190Au
#define GL_REPLACE 0x1E01u
#define GL_MODULATE 0x2100u
#define GL_TEXTURE_ENV_MODE 0x2200u
#define GL_TEXTURE_ENV 0x2300u
#define GL_NEAREST 0x2600u
#define GL_LINEAR 0x2601u
#define GL_TEXTURE_MAG_FILTER 0x2800u
#define GL_TEXTURE_MIN_FILTER 0x2801u
#define GL_TEXTURE_WRAP_S 0x2802u
#define GL_TEXTURE_WRAP_T 0x2803u
#define GL_CLAMP 0x2900u
#define GL_REPEAT 0x2901u
#define GL_COLOR_BUFFER_BIT 0x4000u
#define GL_RGB8 0x8051u
#define GL_RGBA8 0x8058u
#define GL_TEXTURE_3D 0x806Fu
#define GL_TEXTURE_WRAP_R 0x8072u
#define GL_VERTEX_ARRAY 0x8074u
#define GL_COLOR_ARRAY 0x8076u
#define GL_TEXTURE_COORD_ARRAY 0x8078u
#define GL_BGR 0x80E0u
#define GL_BGRA 0x80E1u
#define GL_CLAMP_TO_EDGE 0x812Fu
#define GL_TEXTURE0 0x84C0u
#define GL_TEXTURE1 0x84C1u
#define GL_TEXTURE_MAX_ANISOTROPY_EXT 0x84FEu
#define GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT 0x84FFu
#define GL_FRAGMENT_SHADER 0x8B30u
#define GL_FRAGMENT_SHADER_ARB 0x8B30u
#define GL_VERTEX_SHADER 0x8B31u
#define GL_VERTEX_SHADER_ARB 0x8B31u
#define GL_FLOAT_VEC2 0x8B50u
#define GL_FLOAT_VEC3 0x8B51u
#define GL_FLOAT_VEC4 0x8B52u
#define GL_FLOAT_MAT3 0x8B5Bu
#define GL_FLOAT_MAT4 0x8B5Cu
#define GL_SAMPLER_2D 0x8B5Eu
#define GL_SAMPLER_3D 0x8B5Fu
#define GL_COMPILE_STATUS 0x8B81u
#define GL_OBJECT_COMPILE_STATUS_ARB 0x8B81u
#define GL_LINK_STATUS 0x8B82u
#define GL_OBJECT_LINK_STATUS_ARB 0x8B82u
#define GL_VALIDATE_STATUS 0x8B83u
#define GL_OBJECT_VALIDATE_STATUS_ARB 0x8B83u
#define GL_INFO_LOG_LENGTH 0x8B84u
#define GL_OBJECT_INFO_LOG_LENGTH_ARB 0x8B84u
#define GL_ACTIVE_UNIFORMS 0x8B86u
#define GL_OBJECT_ACTIVE_UNIFORMS_ARB 0x8B86u
#define GL_OBJECT_ACTIVE_UNIFORM_MAX_LENGTH_ARB 0x8B87u
#define GL_FRAMEBUFFER_COMPLETE_EXT 0x8CD5u
#define GL_COLOR_ATTACHMENT0 0x8CE0u
#define GL_COLOR_ATTACHMENT0_EXT 0x8CE0u
#define GL_FRAMEBUFFER_EXT 0x8D40u
#define GLU_SMOOTH 0x186A0u

#define GLEW_OK 0u
#define GLEW_VERSION_2_1 0
#define GLEW_ARB_multitexture 0
#define GLEW_ARB_shader_objects 0
#define GLEW_ARB_framebuffer_object 0
#define GLEW_EXT_framebuffer_object 0
#define GLEW_EXT_gpu_shader4 0

static inline void te4_gl_stub_trap(const char *fn)
{
	fprintf(stderr, "[RENDERER] FATAL: unexpected native GL call %s "
		"in TE4_RENDERER_HAS_NATIVE_GL=0 build\n", fn);
	abort();
}

static inline GLenum glewInit(void) { return 1u; }
static inline const GLubyte *glewGetErrorString(GLenum err)
{
	(void)err;
	return (const GLubyte *)"OpenGL disabled at compile time";
}

#define TE4_GL_STUB_VOID(name, params, body) \
	static inline void name params { body; te4_gl_stub_trap(#name); }
#define TE4_GL_STUB_RET(ret, name, params, body, rv) \
	static inline ret name params { body; te4_gl_stub_trap(#name); return (rv); }

TE4_GL_STUB_VOID(glActiveTexture, (GLenum a), (void)a)
TE4_GL_STUB_VOID(glAttachObjectARB, (GLhandleARB a, GLhandleARB b), (void)a; (void)b)
TE4_GL_STUB_VOID(glBindFramebufferEXT, (GLenum a, GLuint b), (void)a; (void)b)
TE4_GL_STUB_VOID(glBindTexture, (GLenum a, GLuint b), (void)a; (void)b)
TE4_GL_STUB_VOID(glBlendFunc, (GLenum a, GLenum b), (void)a; (void)b)
TE4_GL_STUB_RET(GLenum, glCheckFramebufferStatusEXT, (GLenum a), (void)a, 0u)
TE4_GL_STUB_VOID(glClear, (GLbitfield a), (void)a)
TE4_GL_STUB_VOID(glClearColor, (GLclampf a, GLclampf b, GLclampf c, GLclampf d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(glClearDepth, (GLclampd a), (void)a)
TE4_GL_STUB_VOID(glColor4f, (GLfloat a, GLfloat b, GLfloat c, GLfloat d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(glColorPointer, (GLint a, GLenum b, GLsizei c, const GLvoid *d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(glCompileShaderARB, (GLhandleARB a), (void)a)
TE4_GL_STUB_VOID(glCopyTexSubImage2D, (GLenum a, GLint b, GLint c, GLint d, GLint e, GLint f, GLsizei g, GLsizei h), (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g; (void)h)
TE4_GL_STUB_RET(GLhandleARB, glCreateProgramObjectARB, (void), (void)0, 0u)
TE4_GL_STUB_RET(GLhandleARB, glCreateShaderObjectARB, (GLenum a), (void)a, 0u)
TE4_GL_STUB_VOID(glDeleteFramebuffersEXT, (GLsizei a, const GLuint *b), (void)a; (void)b)
TE4_GL_STUB_VOID(glDeleteObjectARB, (GLhandleARB a), (void)a)
TE4_GL_STUB_VOID(glDeleteTextures, (GLsizei a, const GLuint *b), (void)a; (void)b)
TE4_GL_STUB_VOID(glDepthFunc, (GLenum a), (void)a)
TE4_GL_STUB_VOID(glDetachObjectARB, (GLhandleARB a, GLhandleARB b), (void)a; (void)b)
TE4_GL_STUB_VOID(glDisable, (GLenum a), (void)a)
TE4_GL_STUB_VOID(glDrawArrays, (GLenum a, GLint b, GLsizei c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glDrawBuffers, (GLsizei a, const GLenum *b), (void)a; (void)b)
TE4_GL_STUB_VOID(glEnable, (GLenum a), (void)a)
TE4_GL_STUB_VOID(glEnableClientState, (GLenum a), (void)a)
TE4_GL_STUB_VOID(glFramebufferTexture2DEXT, (GLenum a, GLenum b, GLenum c, GLuint d, GLint e), (void)a; (void)b; (void)c; (void)d; (void)e)
TE4_GL_STUB_VOID(glGenFramebuffersEXT, (GLsizei a, GLuint *b), (void)a; (void)b)
TE4_GL_STUB_VOID(glGenTextures, (GLsizei a, GLuint *b), (void)a; (void)b)
TE4_GL_STUB_VOID(glGetActiveUniformARB, (GLhandleARB a, GLuint b, GLsizei c, GLsizei *d, GLint *e, GLenum *f, GLcharARB *g), (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g)
TE4_GL_STUB_RET(GLenum, glGetError, (void), (void)0, GL_NO_ERROR)
TE4_GL_STUB_VOID(glGetFloatv, (GLenum a, GLfloat *b), (void)a; (void)b)
TE4_GL_STUB_VOID(glGetInfoLogARB, (GLhandleARB a, GLsizei b, GLsizei *c, GLcharARB *d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(glGetIntegerv, (GLenum a, GLint *b), (void)a; (void)b)
TE4_GL_STUB_VOID(glGetObjectParameterivARB, (GLhandleARB a, GLenum b, GLint *c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glGetTexImage, (GLenum a, GLint b, GLenum c, GLenum d, GLvoid *e), (void)a; (void)b; (void)c; (void)d; (void)e)
TE4_GL_STUB_VOID(glGetTexLevelParameteriv, (GLenum a, GLint b, GLenum c, GLint *d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_RET(GLint, glGetUniformLocationARB, (GLhandleARB a, const GLcharARB *b), (void)a; (void)b, -1)
TE4_GL_STUB_VOID(glLinkProgramARB, (GLhandleARB a), (void)a)
TE4_GL_STUB_VOID(glLoadIdentity, (void), (void)0)
TE4_GL_STUB_VOID(glMatrixMode, (GLenum a), (void)a)
TE4_GL_STUB_VOID(glOrtho, (GLdouble a, GLdouble b, GLdouble c, GLdouble d, GLdouble e, GLdouble f), (void)a; (void)b; (void)c; (void)d; (void)e; (void)f)
TE4_GL_STUB_VOID(glPixelStorei, (GLenum a, GLint b), (void)a; (void)b)
TE4_GL_STUB_VOID(glPopAttrib, (void), (void)0)
TE4_GL_STUB_VOID(glPopMatrix, (void), (void)0)
TE4_GL_STUB_VOID(glPushAttrib, (GLbitfield a), (void)a)
TE4_GL_STUB_VOID(glPushMatrix, (void), (void)0)
TE4_GL_STUB_VOID(glReadPixels, (GLint a, GLint b, GLsizei c, GLsizei d, GLenum e, GLenum f, GLvoid *g), (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g)
TE4_GL_STUB_VOID(glRotatef, (GLfloat a, GLfloat b, GLfloat c, GLfloat d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(glScalef, (GLfloat a, GLfloat b, GLfloat c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glScissor, (GLint a, GLint b, GLsizei c, GLsizei d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(glShaderSourceARB, (GLhandleARB a, GLsizei b, const GLcharARB **c, const GLint *d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(glTexCoordPointer, (GLint a, GLenum b, GLsizei c, const GLvoid *d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(glTexImage2D, (GLenum a, GLint b, GLint c, GLsizei d, GLsizei e, GLint f, GLenum g, GLenum h, const GLvoid *i), (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g; (void)h; (void)i)
TE4_GL_STUB_VOID(glTexImage3D, (GLenum a, GLint b, GLint c, GLsizei d, GLsizei e, GLsizei f, GLint g, GLenum h, GLenum i, const GLvoid *j), (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g; (void)h; (void)i; (void)j)
TE4_GL_STUB_VOID(glTexParameterf, (GLenum a, GLenum b, GLfloat c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glTexParameteri, (GLenum a, GLenum b, GLint c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glTexSubImage2D, (GLenum a, GLint b, GLint c, GLint d, GLsizei e, GLsizei f, GLenum g, GLenum h, const GLvoid *i), (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g; (void)h; (void)i)
TE4_GL_STUB_VOID(glTranslatef, (GLfloat a, GLfloat b, GLfloat c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glUniform1ivARB, (GLint a, GLsizei b, const GLint *c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glUniform1fvARB, (GLint a, GLsizei b, const GLfloat *c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glUniform2fvARB, (GLint a, GLsizei b, const GLfloat *c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glUniform3fvARB, (GLint a, GLsizei b, const GLfloat *c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glUniform4fvARB, (GLint a, GLsizei b, const GLfloat *c), (void)a; (void)b; (void)c)
TE4_GL_STUB_VOID(glUseProgramObjectARB, (GLhandleARB a), (void)a)
TE4_GL_STUB_VOID(glValidateProgramARB, (GLhandleARB a), (void)a)
TE4_GL_STUB_VOID(glVertexPointer, (GLint a, GLenum b, GLsizei c, const GLvoid *d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(glViewport, (GLint a, GLint b, GLsizei c, GLsizei d), (void)a; (void)b; (void)c; (void)d)
TE4_GL_STUB_VOID(gluDeleteQuadric, (GLUquadric *a), (void)a)
TE4_GL_STUB_RET(const GLubyte *, gluErrorString, (GLenum a), (void)a, (const GLubyte *)"")
TE4_GL_STUB_RET(GLUquadric *, gluNewQuadric, (void), (void)0, NULL)
TE4_GL_STUB_VOID(gluQuadricNormals, (GLUquadric *a, GLenum b), (void)a; (void)b)
TE4_GL_STUB_VOID(gluQuadricTexture, (GLUquadric *a, GLboolean b), (void)a; (void)b)
TE4_GL_STUB_VOID(gluSphere, (GLUquadric *a, GLdouble b, GLint c, GLint d), (void)a; (void)b; (void)c; (void)d)

#undef TE4_GL_STUB_VOID
#undef TE4_GL_STUB_RET

#endif
