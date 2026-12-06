// 离线语法模型评测：用 librime（与 App 同一个 librime-static.xcframework 的 macOS 切片）
// 部署 rime_ice，逐句输入全拼，取首选与正确答案比对；同时读本进程的
// phys_footprint（iOS/macOS 内核 jetsam 用的同一个口径）与常驻内存。
// 只在 CI 的 Mac 上编译运行，不进 App。
//
// 用法：rime_gram_bench SHARED_DIR USER_DIR CORPUS.tsv OUT.json LABEL
#include <mach/mach.h>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <algorithm>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "rime_api.h"

struct Mem { double footprint_mb, peak_mb, resident_mb; };

static Mem mem() {
  task_vm_info_data_t info{};
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  Mem m{0, 0, 0};
  if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
    m.footprint_mb = info.phys_footprint / 1048576.0;
    m.peak_mb = info.ledger_phys_footprint_peak / 1048576.0;
    m.resident_mb = info.resident_size / 1048576.0;
  }
  return m;
}

static std::u32string utf8to32(const std::string& s) {
  std::u32string out;
  for (size_t i = 0; i < s.size();) {
    unsigned char c = s[i];
    char32_t cp; int n;
    if (c < 0x80) { cp = c; n = 1; }
    else if ((c >> 5) == 6) { cp = c & 0x1f; n = 2; }
    else if ((c >> 4) == 14) { cp = c & 0x0f; n = 3; }
    else { cp = c & 0x07; n = 4; }
    for (int k = 1; k < n && i + k < s.size(); ++k) cp = (cp << 6) | (s[i + k] & 0x3f);
    out.push_back(cp); i += n;
  }
  return out;
}

static int lev(const std::u32string& a, const std::u32string& b) {
  std::vector<int> prev(b.size() + 1), cur(b.size() + 1);
  for (size_t j = 0; j <= b.size(); ++j) prev[j] = (int)j;
  for (size_t i = 1; i <= a.size(); ++i) {
    cur[0] = (int)i;
    for (size_t j = 1; j <= b.size(); ++j)
      cur[j] = std::min({prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)});
    std::swap(prev, cur);
  }
  return prev[b.size()];
}

static std::string esc(const std::string& s) {
  std::string o;
  for (char c : s) { if (c == '"' || c == '\\') o += '\\'; o += c; }
  return o;
}

int main(int argc, char** argv) {
  if (argc != 6) { fprintf(stderr, "usage: %s SHARED USER CORPUS OUT LABEL\n", argv[0]); return 2; }
  const char *shared = argv[1], *user = argv[2], *corpus = argv[3], *outPath = argv[4], *label = argv[5];
  Mem m0 = mem();
  RimeApi* api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.shared_data_dir = shared;
  traits.user_data_dir = user;
  traits.distribution_name = "HamsterBench";
  traits.distribution_code_name = "HamsterBench";
  traits.distribution_version = "1";
  traits.app_name = "rime.HamsterBench";
  traits.min_log_level = 1;  // WARNING 以上
  traits.log_dir = "";       // 输出到 stderr
  api->setup(&traits);
  api->initialize(&traits);
  auto t0 = std::chrono::steady_clock::now();
  // BENCH_NO_DEPLOY=1：只测量（部署已在前一个进程做完），让内存读数不含部署时的堆。
  if (!getenv("BENCH_NO_DEPLOY")) {
    if (api->start_maintenance(True)) api->join_maintenance_thread();
  }
  double deploySec = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();

  RimeSessionId sid = api->create_session();
  if (!sid || !api->select_schema(sid, "rime_ice")) { fprintf(stderr, "select rime_ice failed\n"); return 1; }
  // 预热：第一次组句会加载词典/模型
  api->simulate_key_sequence(sid, "nihao");
  api->clear_composition(sid);
  Mem m1 = mem();

  std::ifstream in(corpus);
  std::string line;
  int total = 0, exact = 0, charErr = 0, charTotal = 0;
  double keyMsMax = 0, seqMsTotal = 0; int keysTotal = 0;
  std::ostringstream rows;
  while (std::getline(in, line)) {
    auto tab = line.find('\t');
    if (tab == std::string::npos) continue;
    std::string keys = line.substr(0, tab), gold = line.substr(tab + 1);
    api->clear_composition(sid);
    // 逐键输入，记录单键最长处理时间（模拟真实打字）
    auto s0 = std::chrono::steady_clock::now();
    for (char c : keys) {
      auto k0 = std::chrono::steady_clock::now();
      api->process_key(sid, (unsigned char)c, 0);
      double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - k0).count();
      if (ms > keyMsMax) keyMsMax = ms;
      ++keysTotal;
    }
    seqMsTotal += std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - s0).count();
    std::string got;
    RIME_STRUCT(RimeContext, ctx);
    if (api->get_context(sid, &ctx)) {
      if (ctx.menu.num_candidates > 0 && ctx.menu.candidates[0].text) got = ctx.menu.candidates[0].text;
      api->free_context(&ctx);
    }
    ++total;
    auto g32 = utf8to32(gold), r32 = utf8to32(got);
    int e = lev(r32, g32);
    charErr += e; charTotal += (int)g32.size();
    if (got == gold) ++exact;
    rows << (total > 1 ? ",\n" : "") << "    {\"keys\":\"" << esc(keys) << "\",\"gold\":\"" << esc(gold)
         << "\",\"got\":\"" << esc(got) << "\",\"ok\":" << (got == gold ? "true" : "false") << "}";
  }
  api->clear_composition(sid);
  Mem m2 = mem();
  api->destroy_session(sid);
  api->finalize();

  std::ofstream out(outPath);
  out << "{\n  \"label\":\"" << esc(label) << "\",\n"
      << "  \"sentences\":" << total << ",\n  \"exact\":" << exact << ",\n"
      << "  \"sentence_accuracy\":" << (total ? 100.0 * exact / total : 0) << ",\n"
      << "  \"char_accuracy\":" << (charTotal ? 100.0 * (charTotal - charErr) / charTotal : 0) << ",\n"
      << "  \"deploy_sec\":" << deploySec << ",\n"
      << "  \"key_ms_max\":" << keyMsMax << ",\n"
      << "  \"key_ms_avg\":" << (keysTotal ? seqMsTotal / keysTotal : 0) << ",\n"
      << "  \"mem_start\":{\"footprint_mb\":" << m0.footprint_mb << ",\"resident_mb\":" << m0.resident_mb << "},\n"
      << "  \"mem_after_init\":{\"footprint_mb\":" << m1.footprint_mb << ",\"resident_mb\":" << m1.resident_mb << "},\n"
      << "  \"mem_after_corpus\":{\"footprint_mb\":" << m2.footprint_mb << ",\"peak_footprint_mb\":" << m2.peak_mb
      << ",\"resident_mb\":" << m2.resident_mb << "},\n"
      << "  \"rows\":[\n" << rows.str() << "\n  ]\n}\n";
  printf("%s: %d/%d exact (%.1f%%), char %.2f%%, footprint init %.1f MB -> end %.1f MB (peak %.1f), resident %.1f MB, key max %.1f ms\n",
         label, exact, total, total ? 100.0 * exact / total : 0,
         charTotal ? 100.0 * (charTotal - charErr) / charTotal : 0,
         m1.footprint_mb, m2.footprint_mb, m2.peak_mb, m2.resident_mb, keyMsMax);
  return 0;
}
