// rime_deployer_main.cc
//
// HamsterSlim CI 构建期 Rime 部署器：与上游 librime 的 rime_deployer 工具
// --build 模式等价，但只用 librime 公开 C API（rime_get_api），直接链接
// 仓库钉住的 librime-static.xcframework 的 macOS 切片——与 App 内 iOS
// 切片是同一次构建的同一份 librime（1.17.0），编译出的 .bin 由 App/键盘
// 运行时经 prebuilt_data_dir 直接加载，键盘扩展进程内不再跑部署
// （3.2.8 在扩展内全量部署被 jetsam 反复杀死的教训）。
//
// 用法（与 build-schema-fixed.sh 的 --deployer 契约一致）：
//   rime_deployer --build [user_data_dir] [shared_data_dir] [staging_dir]
// 目录语义与上游 rime_deployer 的 setup_deployer 保持一致：
//   prebuilt_data_dir 恒为 ${shared_data_dir}/build；
//   staging_dir 缺省为 ${user_data_dir}/build。
// deploy() 依次跑 installation_update / workspace_update /
// user_dict_upgrade / cleanup_trash（与 App 内维护部署同一组任务），
// 同步执行完才返回，成功退出码 0。
//
// 只在 CI 的 macOS runner 上编译运行（见 build-deployer.sh），
// 不进 App 包。

#include <cstdio>
#include <cstring>
#include <string>

#include "rime_api.h"

int main(int argc, char* argv[]) {
  if (argc < 2 || std::strcmp(argv[1], "--build") != 0 || argc > 5) {
    std::fprintf(stderr,
                 "usage: %s --build [user_data_dir] [shared_data_dir] "
                 "[staging_dir]\n",
                 argv[0]);
    return 2;
  }
  const std::string user_dir = argc > 2 ? argv[2] : ".";
  const std::string shared_dir = argc > 3 ? argv[3] : user_dir;
  const std::string staging_dir =
      argc > 4 ? argv[4] : (user_dir + "/build");
  const std::string prebuilt_dir = shared_dir + "/build";

  RIME_STRUCT(RimeTraits, traits);
  traits.shared_data_dir = shared_dir.c_str();
  traits.user_data_dir = user_dir.c_str();
  traits.prebuilt_data_dir = prebuilt_dir.c_str();
  traits.staging_dir = staging_dir.c_str();
  traits.distribution_name = "Hamster";
  traits.distribution_code_name = "Hamster";
  traits.distribution_version = "3.2.9";
  traits.app_name = "rime.hamster_deployer";
  traits.min_log_level = 1;  // WARNING 以上，减少 CI 日志噪音
  traits.log_dir = "";       // 只写 stderr，不落日志文件

  RimeApi* api = rime_get_api();
  if (!api || !api->setup || !api->deployer_initialize || !api->deploy) {
    std::fprintf(stderr, "rime_deployer: rime api unavailable\n");
    return 1;
  }
  std::fprintf(stderr, "rime_deployer: librime version %s\n",
               api->get_version ? api->get_version() : "unknown");

  // 与 App 内 Rime.shared 的调用次序一致：先 setup（日志与部署器目录），
  // 再 deployer_initialize（加载 deployer 模块集），最后 deploy 同步跑完。
  api->setup(&traits);
  api->deployer_initialize(&traits);
  const Bool ok = api->deploy();
  std::fprintf(stderr,
               "rime_deployer: deploy %s (user=%s shared=%s staging=%s)\n",
               ok ? "succeeded" : "FAILED", user_dir.c_str(),
               shared_dir.c_str(), staging_dir.c_str());
  api->finalize();
  return ok ? 0 : 1;
}
