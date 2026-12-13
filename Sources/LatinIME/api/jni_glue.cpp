// QuietKeys: implementations the JNI layer expected from FUTO's jni_utils/jni_common.
#include <jni.h>
#include <string>
#include "jni_utils.h"

std::string jstring2string(JNIEnv *, jstring s) { return s ? s->s : std::string(); }
jstring string2jstring(JNIEnv *, const char *str) { return new _jstring(str); }

namespace latinime {
int registerNativeMethods(JNIEnv *, const char *const, const JNINativeMethod *, const int) { return 0; }
}
