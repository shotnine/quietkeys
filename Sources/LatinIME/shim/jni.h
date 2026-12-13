// QuietKeys: a tiny stand-in for <jni.h> so FUTO Keyboard's LatinIME engine
// (written against Android's Java Native Interface) builds on iOS and Linux
// without a JVM. Arrays and strings are plain C++ objects; class lookups and
// Java method calls are no-ops (only used for optional logging/introspection).
#pragma once
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

typedef int32_t jint;
typedef int64_t jlong;
typedef uint8_t jboolean;
typedef float jfloat;
typedef jint jsize;
#define JNI_TRUE 1
#define JNI_FALSE 0

struct _jobject { virtual ~_jobject() {} };
template <typename T> struct _jarrayT : _jobject {
    std::vector<T> v;
    explicit _jarrayT(size_t n = 0) : v(n) {}
    _jarrayT(const T *p, size_t n) : v(p, p + n) {}
};
struct _jstring : _jobject { std::string s; explicit _jstring(const char *c) : s(c ? c : "") {} };
struct _jobjectArray : _jobject { std::vector<_jobject *> v; };

typedef _jobject *jobject;
typedef _jobject *jclass;
typedef _jstring *jstring;
typedef _jarrayT<jint> *jintArray;
typedef _jarrayT<jfloat> *jfloatArray;
typedef _jarrayT<jboolean> *jbooleanArray;
typedef _jobjectArray *jobjectArray;
typedef void *jmethodID;
typedef struct { char *name; char *signature; void *fnPtr; } JNINativeMethod;

struct JNIEnv {
    template <typename A> jsize GetArrayLength(A a) { return a ? (jsize)a->v.size() : 0; }
    template <typename A, typename T> void getRegion(A a, jsize s, jsize n, T *out) {
        if (a) for (jsize i = 0; i < n && s + i < (jsize)a->v.size(); ++i) out[i] = a->v[s + i];
    }
    template <typename A, typename T> void setRegion(A a, jsize s, jsize n, const T *in) {
        if (a) for (jsize i = 0; i < n && s + i < (jsize)a->v.size(); ++i) a->v[s + i] = in[i];
    }
    void GetIntArrayRegion(jintArray a, jsize s, jsize n, jint *o) { getRegion(a, s, n, o); }
    void GetFloatArrayRegion(jfloatArray a, jsize s, jsize n, jfloat *o) { getRegion(a, s, n, o); }
    void GetBooleanArrayRegion(jbooleanArray a, jsize s, jsize n, jboolean *o) { getRegion(a, s, n, o); }
    void SetIntArrayRegion(jintArray a, jsize s, jsize n, const jint *i) { setRegion(a, s, n, i); }
    void SetFloatArrayRegion(jfloatArray a, jsize s, jsize n, const jfloat *i) { setRegion(a, s, n, i); }
    void SetBooleanArrayRegion(jbooleanArray a, jsize s, jsize n, const jboolean *i) { setRegion(a, s, n, i); }
    jint *GetIntArrayElements(jintArray a, jboolean *) { return a ? a->v.data() : nullptr; }
    void ReleaseIntArrayElements(jintArray, jint *, jint) {}
    jfloat *GetFloatArrayElements(jfloatArray a, jboolean *) { return a ? a->v.data() : nullptr; }
    void ReleaseFloatArrayElements(jfloatArray, jfloat *, jint) {}
    jintArray NewIntArray(jsize n) { return new _jarrayT<jint>(n); }
    jbooleanArray NewBooleanArray(jsize n) { return new _jarrayT<jboolean>(n); }
    jobjectArray NewObjectArray(jsize n, jclass, jobject) { auto a = new _jobjectArray(); a->v.resize(n); return a; }
    jobject GetObjectArrayElement(jobjectArray a, jsize i) { return a && i < (jsize)a->v.size() ? a->v[i] : nullptr; }
    void SetObjectArrayElement(jobjectArray a, jsize i, jobject o) { if (a && i < (jsize)a->v.size()) a->v[i] = o; }
    jsize GetStringUTFLength(jstring s) { return s ? (jsize)s->s.size() : 0; }
    jsize GetStringLength(jstring s) { return s ? (jsize)s->s.size() : 0; } // byte length is fine for our callers
    void GetStringUTFRegion(jstring s, jsize st, jsize n, char *o) { if (s) memcpy(o, s->s.data() + st, n); }
    jstring NewStringUTF(const char *c) { return new _jstring(c); }
    // Local refs created by the engine are owned by it; containers we pass in are owned by the caller.
    void DeleteLocalRef(jobject) {}
    jclass FindClass(const char *) { return nullptr; }
    jmethodID GetMethodID(jclass, const char *, const char *) { return nullptr; }
    jmethodID GetStaticMethodID(jclass, const char *, const char *) { return nullptr; }
    void ExceptionClear() {}
    template <typename... A> jboolean CallBooleanMethod(A...) { return 0; }
    template <typename... A> jobject CallObjectMethod(A...) { return nullptr; }
    template <typename... A> jint CallStaticIntMethod(A...) { return 0; }
    template <typename... A> jobject CallStaticObjectMethod(A...) { return nullptr; }
    template <typename... A> jobject NewObject(A...) { return nullptr; }
    jobject NewDirectByteBuffer(void *, jlong) { return nullptr; }
};
