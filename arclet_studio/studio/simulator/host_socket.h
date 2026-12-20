#pragma once
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <process.h>
#else
#include <arpa/inet.h>
#include <netdb.h>
#include <sys/socket.h>
#include <unistd.h>
#include <cerrno>
#endif

namespace host {
#ifdef _WIN32
using Socket = intptr_t;
inline bool network() {
  static WSADATA data{};
  static bool ok = WSAStartup(MAKEWORD(2, 2), &data) == 0;
  return ok;
}
inline bool nonblocking(Socket fd) {
  u_long value = 1;
  return ioctlsocket(fd, FIONBIO, &value) == 0;
}
inline void disconnect(Socket fd) { closesocket(fd); }
inline bool wouldBlock() { return WSAGetLastError() == WSAEWOULDBLOCK; }
constexpr int nowait = 0, truncatePacket = 0;
#else
using Socket = int;
inline bool network() { return true; }
inline bool nonblocking(Socket) { return true; }
inline void disconnect(Socket fd) { close(fd); }
inline bool wouldBlock() { return errno == EAGAIN || errno == EWOULDBLOCK; }
constexpr int nowait = MSG_DONTWAIT, truncatePacket = MSG_TRUNC;
#endif
}
