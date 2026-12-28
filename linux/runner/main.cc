#include "my_application.h"

#include <malloc.h>

int main(int argc, char** argv) {
#ifdef __GLIBC__
  // By default glibc raises these limits as the app runs and then keeps freed
  // memory to itself, mostly from decoded images.
  mallopt(M_MMAP_THRESHOLD, 128 * 1024);
  mallopt(M_TRIM_THRESHOLD, 128 * 1024);
#endif
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
