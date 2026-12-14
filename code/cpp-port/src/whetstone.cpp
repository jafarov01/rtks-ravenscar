#include "whetstone.hpp"

#include <math.h>
#include <atomic>
static_assert(std::atomic<float>::is_always_lock_free);

namespace whet {
namespace {

std::atomic<float> g_result = 0.0f;   // Ada: Result_Sink
std::atomic<float> g_check = 0.0f;    // Ada: Check_Sink
std::atomic<unsigned> g_anomalies = 0;

constexpr float T = 0.499975f;    // values of the original Algol Whetstone
constexpr float T1 = 0.50025f;
constexpr float T2 = 2.0f;
constexpr int N8 = 10;
constexpr int N9 = 7;

// Ada: procedure P3 (X, Y : Float; Z : in out Float): reads the previous Z.
inline void p3(float x, float y, float& z) {
  const float xtemp = T * (z + x);
  const float ytemp = T * (xtemp + y);
  z = (xtemp + ytemp) / T2;
}

}  // namespace

void small_whetstone(unsigned kilo_whets) {
  const float y = 1.0f;
  float e1[N9 + 1];               // Ada: array (1 .. N9); index 0 unused
  float z = 0.0f;
  float sum = 0.0f;
  int ij = 1, ik = 2, il = 3;

  for (unsigned outer = 1; outer <= kilo_whets; ++outer) {
    ij = 1; ik = 2; il = 3;       // repair: reset every iteration
    for (int i = 1; i <= N9; ++i) e1[i] = 0.0f;     // Clear_Array

    // Module 6: integer arithmetic
    ij = (ik - ij) * (il - ik);
    ik = il - (ik - ij);
    il = (il - ik) * (ik + il);
    if ((ik - 1) < 1 || (il - 1) < 1) {
      ++g_anomalies;                                // "Parameter error 3"
    } else if ((ik - 1) > N9 || (il - 1) > N9) {
      ++g_anomalies;                                // "Parameter error 4"
    } else {
      e1[il - 1] = static_cast<float>(ij + ik + il);
      e1[ik - 1] = sinf(static_cast<float>(il));
    }

    // Module 8: procedure calls
    z = e1[4];
    for (int inner = 1; inner <= N8; ++inner) {
      p3(y * static_cast<float>(inner), y + z, z);
    }

    // Second version of module 6
    ij = il - (il - 3) * ik;
    il = (il - ik) * (ik - ij);
    ik = (il - ik) * ik;
    if ((il - 1) < 1) {
      ++g_anomalies;                                // "Parameter error 5"
    } else if ((il - 1) > N9) {
      ++g_anomalies;                                // "Parameter error 6"
    } else {
      e1[il - 1] = static_cast<float>(ij + ik + il);
    }
    if ((ik + 1) > N9) {
      ++g_anomalies;                                // "Parameter error 7"
    } else if ((ik + 1) < 1) {
      ++g_anomalies;                                // "Parameter error 8"
    } else {
      e1[ik + 1] = fabsf(cosf(z));
    }

    // Module 11: standard mathematical functions. As in the repaired Ada:
    // argument 1 + |e1[N9]| + |z| (positive, and about 10 because z is the
    // result of the module-8 chain, never 1.0); no doubling of the sum.
    const float arg = 1.0f + fabsf(e1[N9]) + fabsf(z);
    if (!(arg > 0.0f)) ++g_anomalies;
    z = sqrtf(expf(logf(arg) / T1));
    sum = sum + z;
  }

  g_result = sum;
  g_check = e1[1] + e1[2] + e1[3] + e1[4];
}

unsigned anomalies() { return g_anomalies; }
float last_result() { return g_result; }
float last_check() { return g_check; }

}  // namespace whet
