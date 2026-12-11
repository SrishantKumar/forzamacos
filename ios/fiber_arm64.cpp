#define _XOPEN_SOURCE 700
#include <rex/platform/thread.h>

#include <cassert>
#include <cstdlib>
#include <cstring>
#include <memory>

namespace rex::platform {
namespace {
thread_local Fiber* current_fiber = nullptr;

// A parked stack starts with the nonvolatile AArch64 registers and FP state.
struct alignas(16) SavedFrame {
  uint64_t x19_to_x29[11], lr;
  uint64_t d8_to_d15[8], fpcr, fpsr;
};
static_assert(sizeof(SavedFrame) == 176);
static_assert(offsetof(SavedFrame, lr) == 88);
extern "C" void forza_swap_fiber(void** parked_stack, void* next_stack);
}  // namespace

Fiber* Fiber::GetCurrent() { return current_fiber; }

Fiber* Fiber::ConvertCurrentThread() {
  if (!current_fiber) {
    current_fiber = new Fiber();
    current_fiber->is_thread_fiber_ = true;
  }
  return current_fiber;
}

Fiber* Fiber::Create(size_t size, void (*entry)(void*), void* arg) {
  if (!entry || size < sizeof(SavedFrame) + 16) return nullptr;
  auto fiber = std::make_unique<Fiber>();
  fiber->stack_.resize(size);
  fiber->entry_ = entry;
  fiber->arg_ = arg;
  auto stack_top = reinterpret_cast<uintptr_t>(fiber->stack_.data() + size) & ~uintptr_t{15};
  auto* frame = reinterpret_cast<void*>(stack_top - sizeof(SavedFrame));
  SavedFrame initial{};
  initial.lr = reinterpret_cast<uintptr_t>(&Trampoline);
  asm volatile("mrs %0, fpcr" : "=r"(initial.fpcr));
  asm volatile("mrs %0, fpsr" : "=r"(initial.fpsr));
  std::memcpy(frame, &initial, sizeof(initial));
  fiber->context_.uc_stack.ss_sp = frame;
  return fiber.release();
}

void Fiber::Trampoline() {
  current_fiber->entry_(current_fiber->arg_);
  std::abort();  // FiberEntryPoint must switch back to the owning thread.
}

void Fiber::SwitchTo(Fiber* target) {
  Fiber* from = current_fiber;
  if (from == target) return;
  current_fiber = target;
  forza_swap_fiber(&from->context_.uc_stack.ss_sp, target->context_.uc_stack.ss_sp);
}

void Fiber::Destroy() {
  if (this == current_fiber) {
    assert(is_thread_fiber_);
    current_fiber = nullptr;
  }
  delete this;
}
}  // namespace rex::platform

asm(R"(
.text
.p2align 2
.private_extern _forza_swap_fiber
_forza_swap_fiber:
  sub sp, sp, #176
  stp x19, x20, [sp]
  stp x21, x22, [sp, #16]
  stp x23, x24, [sp, #32]
  stp x25, x26, [sp, #48]
  stp x27, x28, [sp, #64]
  stp x29, x30, [sp, #80]
  stp d8, d9, [sp, #96]
  stp d10, d11, [sp, #112]
  stp d12, d13, [sp, #128]
  stp d14, d15, [sp, #144]
  mrs x9, fpcr
  mrs x10, fpsr
  stp x9, x10, [sp, #160]
  mov x9, sp
  str x9, [x0]
  mov sp, x1
  ldp x9, x10, [sp, #160]
  msr fpcr, x9
  msr fpsr, x10
  ldp d14, d15, [sp, #144]
  ldp d12, d13, [sp, #128]
  ldp d10, d11, [sp, #112]
  ldp d8, d9, [sp, #96]
  ldp x29, x30, [sp, #80]
  ldp x27, x28, [sp, #64]
  ldp x25, x26, [sp, #48]
  ldp x23, x24, [sp, #32]
  ldp x21, x22, [sp, #16]
  ldp x19, x20, [sp]
  add sp, sp, #176
  ret
)");
