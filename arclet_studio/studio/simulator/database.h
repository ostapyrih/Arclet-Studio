#pragma once
#include "host_io.h"
#include <arclet/database_abi.h>
#include "engine/service_ops.h"
#include <cstring>

// Single producer/consumer mailbox shared with database_bridge.py. Only the
// owner writes payload bytes. State 0 = free, 1 = worker owns, 2 = reply.
namespace studio_db {
constexpr size_t kBody = 128;
static uint8_t *slot;
static ArcDatabaseRequest request;
static uint8_t body[ARC_DATABASE_MAX_JSON];
static uint32_t offset, remaining;
enum Phase { Idle, Upload, Queued, Waiting, Reading };
static Phase phase;
static bool files;

inline bool connect(const char *path) {
  slot = reinterpret_cast<uint8_t *>(host::mapMedia(path, kBody + sizeof body));
  return slot != nullptr;
}
inline uint8_t state() { return __atomic_load_n(slot, __ATOMIC_ACQUIRE); }
inline void publish(uint8_t value) { __atomic_store_n(slot, value, __ATOMIC_RELEASE); }

// A cancelled request can still own the slot. Never overwrite it or deliver
// its reply to the next caller.
inline void submit() {
  phase = Queued;
  if (state() == 1) return;
  slot[1] = 0;
  slot[2] = request.method;
  slot[3] = files;
  memcpy(slot + 4, &request.schema, 4);
  memcpy(slot + 8, &request.revision, 8);
  memcpy(slot + 16, &request.length, 2);
  memcpy(slot + 18, request.collection, 49);
  memcpy(slot + 67, request.key, 49);
  memcpy(slot + kBody, body, request.length);
  phase = Waiting;
  publish(1);
}

inline int32_t service(int32_t op, uint32_t arg, ArcLocal *msg) {
  const bool storage = op >= ARC_OP_FILES_BEGIN && op <= ARC_OP_FILES_CANCEL;
  if (storage) op = ARC_OP_DATABASE_BEGIN + (op - ARC_OP_FILES_BEGIN);
  if (phase != Idle && files != storage && op != ARC_OP_DATABASE_BEGIN) return ARC_DATABASE_INVALID;
  if (op == ARC_OP_DATABASE_BEGIN) {
    if (phase != Idle) return ARC_DATABASE_BUSY;
    if (msg->size != sizeof request) return ARC_DATABASE_INVALID;
    memcpy(&request, msg->data, sizeof request);
    if (request.reserved || !memchr(request.collection, 0, 49) || !memchr(request.key, 0, 49) ||
        request.method < ARC_DATABASE_GET || request.method > ARC_DATABASE_DELETE ||
        (request.method == ARC_DATABASE_PUT ? request.length < (storage ? 1 : 2) || request.length > sizeof body
                                            : request.length != 0)) return ARC_DATABASE_INVALID;
    files = storage;
    offset = 0;
    if (request.length) phase = Upload;
    else submit();
    return 0;
  }
  if (op == ARC_OP_DATABASE_WRITE && phase == Upload) {
    if (arg != offset || !msg->size || offset + msg->size > request.length) return ARC_DATABASE_INVALID;
    memcpy(body + offset, msg->data, msg->size);
    offset += msg->size;
    if (offset == request.length) submit();
    return 0;
  }
  if (op == ARC_OP_DATABASE_POLL) {
    if (phase == Queued) submit();
    if (phase == Queued) return 0;
    if (phase != Waiting) return ARC_DATABASE_INVALID;
    if (state() != 2) return 0;
    ArcDatabaseResult result{};
    int32_t code;
    memcpy(&code, slot + 116, 4);
    memcpy(&result.schema, slot + 4, 4);
    memcpy(&result.revision, slot + 8, 8);
    memcpy(&result.length, slot + 16, 2);
    phase = Idle;
    if (code == 200 && result.length && result.length <= sizeof body) {
      remaining = result.length;
      offset = 0;
      memcpy(body, slot + kBody, remaining);
      phase = Reading;
    } else if (result.length || code == 200) {
      code = ARC_DATABASE_PROTOCOL;
    }
    publish(0);
    memcpy(msg->data, &result, sizeof result);
    msg->size = sizeof result;
    return code;
  }
  if (op == ARC_OP_DATABASE_READ && phase == Reading) {
    if (arg != offset || !msg->size) return ARC_DATABASE_INVALID;
    uint32_t n = msg->size < remaining ? msg->size : remaining;
    memcpy(msg->data, body + offset, n);
    offset += n;
    remaining -= n;
    if (!remaining) phase = Idle;
    return int32_t(n);
  }
  if (op == ARC_OP_DATABASE_CANCEL) {
    if (phase == Waiting) __atomic_store_n(slot + 1, uint8_t(1), __ATOMIC_RELEASE);
    phase = Idle;
    return 0;
  }
  return ARC_DATABASE_INVALID;
}
}  // namespace studio_db
