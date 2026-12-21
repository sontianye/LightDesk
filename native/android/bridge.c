#include "Bridge.h"

#include <jni.h>

// All callbacks run inside the same Java network-thread invocation. The
// compressed buffer is borrowed until packet() returns, never queued by Java.
typedef struct {
  JNIEnv* env;
  jobject receiver;
  jmethodID packet;
} Sink;

static bool packet(void* ctx, uint8_t kind, const uint8_t* bytes, size_t len) {
  Sink* s = ctx;
  JNIEnv* e = s->env;
  jobject view = (*e)->NewDirectByteBuffer(e, (void*)bytes, len);
  if (!view) return false;
  jboolean ok =
      (*e)->CallBooleanMethod(e, s->receiver, s->packet, (jint)kind, view);
  (*e)->DeleteLocalRef(e, view);
  return ok;
}
JNIEXPORT jlong JNICALL Java_local_lightdesk_viewer_Session_create(JNIEnv* e,
                                                                   jclass c) {
  return (jlong)ld_client();
}
JNIEXPORT void JNICALL
Java_local_lightdesk_viewer_Session_run(JNIEnv* e, jobject self, jlong handle,
                                        jstring invitation, jstring options) {
  Sink sink = {e, self,
               (*e)->GetMethodID(e, (*e)->GetObjectClass(e, self), "packet",
                                 "(ILjava/nio/ByteBuffer;)Z")};
  if (!sink.packet) return;
  const char* code = (*e)->GetStringUTFChars(e, invitation, NULL);
  const char* settings = (*e)->GetStringUTFChars(e, options, NULL);
  if (code && settings)
    ld_run((LDClient*)handle, code, settings, &sink, packet);
  if (code) (*e)->ReleaseStringUTFChars(e, invitation, code);
  if (settings) (*e)->ReleaseStringUTFChars(e, options, settings);
}
JNIEXPORT void JNICALL Java_local_lightdesk_viewer_Session_send(
    JNIEnv* e, jclass c, jlong h, jbyteArray data, jboolean motion) {
  jsize n = (*e)->GetArrayLength(e, data);
  if (n <= 0 || n > 8192) return;
  jbyte* bytes = (*e)->GetByteArrayElements(e, data, NULL);
  if (!bytes) return;
  ld_input((LDClient*)h, (const uint8_t*)bytes, n, motion);
  (*e)->ReleaseByteArrayElements(e, data, bytes, JNI_ABORT);
}
JNIEXPORT void JNICALL Java_local_lightdesk_viewer_Session_stop(JNIEnv* e,
                                                                jclass c,
                                                                jlong h) {
  ld_stop((LDClient*)h);
}
JNIEXPORT void JNICALL Java_local_lightdesk_viewer_Session_release(JNIEnv* e,
                                                                   jclass c,
                                                                   jlong h) {
  ld_release((LDClient*)h);
}
