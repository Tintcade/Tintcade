#ifndef TINTCADE_IDLE_MEMORY_H_
#define TINTCADE_IDLE_MEMORY_H_

#include <malloc.h>
#include <sys/mman.h>

#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>

// For a program that will not be used for a while: gives back what is free, and
// lets the system compress the rest. It is there again, page by page, as soon as
// it is needed. Without compressed swap it would have to come from a disk, which
// takes too long, so then only free memory is given back.
inline void give_back_memory() {
#ifdef __GLIBC__
  malloc_trim(0);
#endif
#ifdef MADV_PAGEOUT
  std::string line;
  bool compressed = false;
  std::ifstream swaps("/proc/swaps");
  while (std::getline(swaps, line)) {
    compressed = compressed || line.compare(0, 9, "/dev/zram") == 0;
  }
  if (!compressed) return;
  std::ifstream maps("/proc/self/maps");
  while (std::getline(maps, line)) {
    unsigned long from = 0, to = 0, inode = 1;
    char mode[5] = "";
    if (std::sscanf(line.c_str(), "%lx-%lx %4s %*s %*s %lu", &from, &to, mode,
                    &inode) != 4 ||
        inode != 0 || mode[0] != 'r' || mode[1] != 'w' || mode[3] != 'p' ||
        line.find("[stack]") != std::string::npos) {
      continue;
    }
    // Memory of a driver refuses this, which does no harm.
    madvise(reinterpret_cast<void*>(from), to - from, MADV_PAGEOUT);
  }
#endif
}

#endif  // TINTCADE_IDLE_MEMORY_H_
