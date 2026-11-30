// Sleep instead of spin in the game's frame limiter (sub_826588F8).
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

#include <rex/chrono/clock.h>
#include <rex/hook.h>
#include <rex/ppc.h>

#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <thread>

// sub_826588F8(timer, hz) waits until the next tick of a guest timer and then
// updates it (sub_82658868). Guest code, 0x826588F8..0x826589A0:
//
//   r30 = timer; r8 = (int32)hz             (tdllei traps when hz <= 0)
//   target = ld 0(timer) + ld 24(timer) / hz   (start + frequency / hz)
//   loop: now = mftb (sub_8281FC90)
//         if now < target: 256 x { cctpl; or r31,r13,r31 x16 }; retry
//   sub_82658868(timer)                      (start = now, elapsed, delta)
//
// cctpl only lowers the SMT priority so the sibling hardware thread runs; on a
// PC the loop keeps a host core at 100% for most of every frame (a handheld's
// fans spin up in the menus). This body computes the same target and sleeps
// until shortly before it, then finishes with short waits so the frame still
// ends on the same tick.
//
// Off switch: REX_FRAME_LIMITER_SPIN=1 restores the spinning wait at run time.

REX_EXTERN(sub_82658868);

namespace {

// Linux-only file: the 0xE0000000 physical view is mapped at its 4 KB offset by
// mmap itself, so guest addresses need no host offset here (see
// rex::memory::detail::PhysicalHostOffset; only Windows and macOS arm64 add one).
uint64_t LoadGuestU64(uint8_t* base, uint32_t address) {
  return __builtin_bswap64(*reinterpret_cast<volatile uint64_t*>(base + address));
}

bool SpinRequested() {
  static const bool spin = [] {
    const char* value = std::getenv("REX_FRAME_LIMITER_SPIN");
    return value && value[0] == '1';
  }();
  return spin;
}

void WaitForGuestTick(int64_t target) {
  using namespace std::chrono;
  const double ticks_per_second = double(rex::chrono::Clock::guest_tick_frequency());
  while (true) {
    const int64_t remaining = target - int64_t(rex::chrono::Clock::QueryGuestTickCount());
    if (remaining <= 0) return;
    if (SpinRequested() || ticks_per_second <= 0.0) {
      std::this_thread::yield();
      continue;
    }
    const auto left = duration<double>(double(remaining) / ticks_per_second);
    if (left > milliseconds(2)) {
      // Wake about 1 ms early: sleep overshoot on Linux is typically 50-100 us.
      std::this_thread::sleep_for(duration_cast<microseconds>(left - milliseconds(1)));
    } else if (left > microseconds(200)) {
      std::this_thread::sleep_for(microseconds(100));
    } else {
      std::this_thread::yield();
    }
  }
}

}  // namespace

REX_HOOK_RAW(sub_826588F8) {
  const uint32_t timer = ctx.r3.u32;
  const int32_t hz = ctx.r4.s32;

  if (hz > 0) {
    const int64_t start = int64_t(LoadGuestU64(base, timer + 0));
    const int64_t frequency = int64_t(LoadGuestU64(base, timer + 24));
    WaitForGuestTick(start + frequency / hz);
  }

  // Tail of the guest function: sub_82658868(timer) with its own frame below
  // ours, as the original did after `stwu r1,-128(r1)`.
  ctx.r1.u32 -= 128;
  ctx.r3.u64 = timer;
  sub_82658868(ctx, base);
  ctx.r1.u32 += 128;
}
