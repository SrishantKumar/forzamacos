#include <rex/ppc/context.h>

#include <cassert>
#include <cmath>
#include <limits>
#include <simde/x86/sse4.1.h>

void ForzaContactSquaredDistance(PPCVRegister&, PPCVRegister&);

int main() {
  const float max = std::numeric_limits<float>::max();
  const float inf = std::numeric_limits<float>::infinity();
  auto squared = [](float x, float y, float z) {
    PPCVRegister input{}, result{};
    // Guest x,y,z occupy host lanes 3,2,1. Lane 0 is ignored.
    const auto v = simde_mm_set_ps(x, y, z, std::numeric_limits<float>::infinity());
    simde_mm_store_ps(input.f32, v);
    simde_mm_store_ps(result.f32, simde_mm_dp_ps(v, v, 0xEF));
    ForzaContactSquaredDistance(result, input);
    for (int i = 1; i < 4; ++i) assert(result.u32[i] == result.u32[0]);
    return result.f32[0];
  };
  const float initial = squared(-max, -max, -max);
  assert(std::isnan(initial));
  assert(!(std::numeric_limits<float>::epsilon() * max >= max - initial));
  assert(squared(3, 4, 0) == 25);
  assert(squared(inf, 0, 0) == inf);
}
