#include "aven_download_repository_bridge.h"

#include <cstdlib>
#include <filesystem>
#include <future>
#include <iostream>
#include <memory>
#include <string>
#include <thread>
#include <vector>

namespace {

constexpr char kWork[] = "DE000000-0000-0000-0000-000000000001";
constexpr char kPersonal[] = "DE000000-0000-0000-0000-000000000002";
constexpr char kFirst[] = "de000000-0000-0000-0000-000000000003";
constexpr char kSecond[] = "de000000-0000-0000-0000-000000000004";

void Check(bool condition, const char* failure) {
  if (!condition) {
    std::cerr << failure << '\n';
    std::abort();
  }
}

struct Row {
  std::string profile;
  std::string guid;
  std::string name;
  std::string host;
  std::string kind;
  double started;
  int64_t total;
  uint32_t flags;
};

std::vector<Row> Visit(AvenDownloadRepositoryHandle repository,
                       const char* profile,
                       const char* query = nullptr,
                       int32_t limit = 80,
                       const Row* before = nullptr) {
  struct Projection {
    std::thread::id sequence;
    std::vector<Row> rows;
  } result{std::this_thread::get_id(), {}};
  const auto status = aven_download_repository_visit(
      repository, profile, query, "document", -1, 0,
      before ? before->started : 0, before ? before->guid.c_str() : nullptr,
      limit, &result,
      [](void* context, const char* profile, const char* guid, const char* name,
         const char* host, const char* kind, double started, int64_t,
         int64_t total, int64_t, int32_t, uint32_t flags) {
        auto& output = *static_cast<Projection*>(context);
        Check(std::this_thread::get_id() == output.sequence,
              "The visitor must run synchronously on the owner sequence");
        output.rows.push_back(
            {profile, guid, name, host, kind, started, total, flags});
      });
  Check(status == AVEN_DOWNLOAD_REPOSITORY_OK, "Visit failed");
  return result.rows;
}

using Repository =
    std::unique_ptr<void, decltype(&aven_download_repository_close)>;

Repository Open(const std::filesystem::path& path) {
  const auto text = path.u8string();
  int32_t status = -1;
  Repository repository(
      aven_download_repository_open(reinterpret_cast<const char*>(text.c_str()),
                                    &status),
      aven_download_repository_close);
  Check(repository && status == AVEN_DOWNLOAD_REPOSITORY_OK,
        "Could not open the SQLite repository on its worker");
  return repository;
}

std::vector<Row> WorkspaceOnWorker(const std::filesystem::path& path) {
  auto repository = Open(path);
  const AvenDownloadRepositorySnapshot first{
      kFirst,
      "Caf\xC3\xA9 report.txt",
      "",
      "https://source.example/path?q=secret",
      "text/plain",
      "document",
      nullptr,
      30,
      1,
      -1,
      2,
      0,
      AVEN_DOWNLOAD_REPOSITORY_PAUSED};
  AvenDownloadRepositorySnapshot second = first;
  second.guid = kSecond;
  second.name = "Budget.txt";
  second.started = 20;
  Check(aven_download_repository_upsert(repository.get(), kWork, &first, 1) ==
                AVEN_DOWNLOAD_REPOSITORY_OK &&
            aven_download_repository_upsert(repository.get(), kPersonal, &first,
                                            1) == AVEN_DOWNLOAD_REPOSITORY_OK,
        "The same Chromium GUID is independent in different profiles");
  auto collision = first;
  collision.started += 1;
  const AvenDownloadRepositorySnapshot rejected[] = {second, collision};
  Check(aven_download_repository_upsert(repository.get(), kWork, rejected, 2) ==
                AVEN_DOWNLOAD_REPOSITORY_INVALID &&
            Visit(repository.get(), kWork).size() == 1,
        "A failed batch must roll back even after an earlier row was written");
  auto unsafe = first;
  unsafe.source = "https://user:password@source.example/";
  Check(aven_download_repository_upsert(repository.get(), kWork, &unsafe, 1) ==
            AVEN_DOWNLOAD_REPOSITORY_INVALID,
        "Credential-bearing source rejected");
  unsafe.source = first.source;
  unsafe.name = "/private/report.txt";
  Check(aven_download_repository_upsert(repository.get(), kWork, &unsafe, 1) ==
            AVEN_DOWNLOAD_REPOSITORY_INVALID,
        "A row filename must never carry an absolute path");
  unsafe.name = first.name;
  unsafe.state = 17;
  Check(aven_download_repository_upsert(repository.get(), kWork, &unsafe, 1) ==
                AVEN_DOWNLOAD_REPOSITORY_INVALID &&
            aven_download_repository_upsert(repository.get(), nullptr, &first,
                                            1) ==
                AVEN_DOWNLOAD_REPOSITORY_INVALID &&
            aven_download_repository_upsert(repository.get(), kWork, &first,
                                            257) ==
                AVEN_DOWNLOAD_REPOSITORY_INVALID,
        "Invalid enum, nil profile, and overlarge batch must fail");
  Check(aven_download_repository_upsert(repository.get(), kWork, &second, 1) ==
            AVEN_DOWNLOAD_REPOSITORY_OK,
        "A later bounded update must remain usable");

  repository.reset();
  repository = Open(path);
  const auto found = Visit(repository.get(), kWork, "cafe sour");
  Check(found.size() == 1 && found[0].profile == kWork &&
            found[0].guid == "DE000000-0000-0000-0000-000000000003" &&
            found[0].name == first.name && found[0].host == "source.example" &&
            found[0].kind == "document" && found[0].total == 0 &&
            found[0].flags == AVEN_DOWNLOAD_REPOSITORY_PAUSED,
        "Unicode search and path-free worker projection must survive reopen");
  const auto first_page = Visit(repository.get(), kWork, nullptr, 1);
  Check(first_page.size() == 1, "Expected a first page");
  const auto second_page =
      Visit(repository.get(), kWork, nullptr, 1, &first_page[0]);
  Check(first_page.size() == 1 && second_page.size() == 1 &&
            first_page[0].guid != second_page[0].guid &&
            second_page[0].name == second.name,
        "Pagination uses the previous stable item and timestamp");
  Check(aven_download_repository_remove(repository.get(), kWork, kFirst) ==
                AVEN_DOWNLOAD_REPOSITORY_OK &&
            Visit(repository.get(), kWork, "cafe").empty() &&
            Visit(repository.get(), kPersonal, "cafe").size() == 1,
        "Index removal must affect only the exact profile and GUID");
  return found;
}

}  // namespace

int main(int argc, char** argv) {
  Check(argc == 2 && aven_download_repository_version() == 1,
        "Provide a new disposable fixture directory and use ABI version one");
  const auto directory = std::filesystem::absolute(argv[1]);
  Check(std::filesystem::is_directory(directory) &&
            std::filesystem::is_empty(directory),
        "Fixture directory must be empty");
  const auto path =
      directory / std::filesystem::path(u8"t\u00e9l\u00e9chargements.sqlite");
  const auto ui_thread = std::this_thread::get_id();
  auto ui_owner = std::make_shared<int>(1);
  std::weak_ptr<int> request_owner = ui_owner;
  std::promise<void> ready;
  auto may_finish = ready.get_future();
  auto owned_rows = std::async(std::launch::async, [&] {
    Check(std::this_thread::get_id() != ui_thread,
          "Repository must run off UI");
    may_finish.wait();
    return WorkspaceOnWorker(path);
  });

  ui_owner.reset();
  ready.set_value();
  const auto reply = owned_rows.get();
  Check(request_owner.expired() && reply.size() == 1 &&
            reply[0].name == "Caf\xC3\xA9 report.txt",
        "A late reply holds only its owned data after presentation and DB "
        "teardown");
  std::cout << "Download repository worker ABI fixture passed.\n";
}
