// Sleep between polls while the render thread waits for the GPU (sub_82723220).
//
// Copyright (c) 2026, world-cup-2010-pc-port contributors
// All rights reserved.
//
// BSD 3-Clause License
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions are met:
//
// 1. Redistributions of source code must retain the above copyright notice,
//    this list of conditions and the following disclaimer.
//
// 2. Redistributions in binary form must reproduce the above copyright notice,
//    this list of conditions and the following disclaimer in the documentation
//    and/or other materials provided with the distribution.
//
// 3. Neither the name of the copyright holder nor the names of its
//    contributors may be used to endorse or promote products derived from this
//    software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
// ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE
// LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.

#include <rex/hook.h>
#include <rex/ppc.h>

#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <thread>

// sub_82731880 waits for the GPU to read past a ring-buffer position: while
// the read pointer (*(device + 10896)) has not passed the target it calls the
// poll step sub_82723220, which spins 4 x 8 `db16cyc` under `cctpl`, reads the
// time (sub_82826890) and runs the 5000-tick GPU-hang check (sub_82734e70).
// db16cyc/cctpl only yield the core to the sibling hardware thread on the
// console, so on a PC the render thread holds a host core at 100% for every
// GPU wait.
//
// This hook sleeps briefly and then runs the unchanged guest poll step
// (__imp__sub_82723220, the generated body), so the wait logic, its timeout
// and its return value stay exactly the guest's; only the poll rate drops.
//
// REX_GPU_WAIT_SLEEP_US=N sets the pause per poll (default 100, 0 = spin as on
// the console, maximum 1000).

REX_EXTERN(__imp__sub_82723220);

namespace {

std::chrono::microseconds PollPause() {
  static const std::chrono::microseconds pause = [] {
    const char* value = std::getenv("REX_GPU_WAIT_SLEEP_US");
    long micros = value ? std::strtol(value, nullptr, 10) : 100;
    if (micros < 0) micros = 0;
    if (micros > 1000) micros = 1000;
    return std::chrono::microseconds(micros);
  }();
  return pause;
}

}  // namespace

REX_HOOK_RAW(sub_82723220) {
  if (const auto pause = PollPause(); pause.count() > 0) {
    std::this_thread::sleep_for(pause);
  }
  __imp__sub_82723220(ctx, base);
}
