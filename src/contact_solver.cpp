#include <rex/ppc/context.h>
#include <rex/ppc/fpu.h>

void ForzaContactSquaredDistance(PPCVRegister& distance, PPCVRegister& estimate) {
  // Xenon distinguishes finite overflow (QNaN) from an infinite operand.
  // The guest uses the unordered comparison to start a new contact simplex.
  if (distance.u32[0] == 0x7f800000u) [[unlikely]] {
    const auto v = simde_mm_load_ps(estimate.f32);
    simde_mm_store_ps(distance.f32, rex::ppc::simd::DotProduct3(v, v));
  }
}
