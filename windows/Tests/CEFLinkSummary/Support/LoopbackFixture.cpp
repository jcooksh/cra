#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>

#include "LoopbackFixture.h"

#include <array>
#include <atomic>
#include <memory>
#include <string>
#include <thread>

struct CraCefFixture {
    SOCKET listener = INVALID_SOCKET;
    uint16_t port = 0;
    std::atomic<bool> stopping = false;
    std::array<std::atomic<int32_t>, 4> requests{};
    std::thread worker;

    ~CraCefFixture() {
        stopping = true;
        if (listener != INVALID_SOCKET) closesocket(listener);
        if (worker.joinable()) worker.join();
        WSACleanup();
    }

    void respond(SOCKET connection) {
        const DWORD timeout = 2500;
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char *>(&timeout), sizeof(timeout));
        char input[4096];
        std::string line;
        while (line.size() < sizeof(input) && line.find("\r\n") == std::string::npos) {
            const int count = recv(connection, input, sizeof(input), 0);
            if (count <= 0) return;
            line.append(input, count);
        }
        const auto first = line.find(' ');
        const auto second = line.find(' ', first == std::string::npos ? 0 : first + 1);
        if (first == std::string::npos || second == std::string::npos || line.substr(0, first) != "GET") return;
        const auto path = line.substr(first + 1, second - first - 1);

        std::string status = "404 Not Found", location, body;
        if (path == "/redirect") {
            ++requests[0];
            status = "302 Found";
            location = "/page";
        } else if (path == "/page") {
            ++requests[1];
            status = "200 OK";
            body = "<!doctype html><title>Cra CEF fixture</title><p>cef-real-engine-receipt</p>";
        } else if (path == "/forbidden") {
            ++requests[2];
            status = "302 Found";
            location = "http://127.0.0.1:" + std::to_string(port) + "/blocked";
        } else if (path == "/blocked") {
            ++requests[3];
            status = "200 OK";
            body = "<!doctype html><p>This route must not be requested by the original summary service.</p>";
        } else if (path == "/browser" || path == "/browser-next") {
            status = "200 OK";
            const bool next = path == "/browser-next";
            body = "<!doctype html><meta charset=utf-8><title>Loading fixture</title>"
                   "<style>body {margin:0; font:30px 'Segoe UI',sans-serif; color:white;"
                   "background:#163B55;} main {margin:52px;} #marker {position:fixed; width:25vw;"
                   "height:24vh; left:72vw; bottom:5vh; background:";
            body += next ? "#D97430" : "#19AA74";
            body += ";}</style><main><h1>Cra page lifecycle</h1><p id=message></p></main><div id=marker></div>"
                    "<script>document.title='";
            body += next ? "Cra CEF next document" : "Cra CEF rendered document";
            body += "'; document.getElementById('message').textContent=document.title;</script>";
        }
        std::string response = "HTTP/1.1 " + status + "\r\nConnection: close\r\nContent-Type: text/html; charset=utf-8\r\n";
        if (!location.empty()) response += "Location: " + location + "\r\n";
        response += "Content-Length: " + std::to_string(body.size()) + "\r\n\r\n" + body;
        for (size_t sent = 0; sent < response.size();) {
            const int count = send(connection, response.data() + sent, static_cast<int>(response.size() - sent), 0);
            if (count <= 0) return;
            sent += count;
        }
    }

    void serve() {
        while (!stopping) {
            const SOCKET connection = accept(listener, nullptr, nullptr);
            if (connection == INVALID_SOCKET) return;
            respond(connection);
            closesocket(connection);
        }
    }
};

CraCefFixture *craCefFixtureStart(uint16_t *port) {
    if (!port) return nullptr;
    WSADATA version{};
    if (WSAStartup(MAKEWORD(2, 2), &version) != 0) return nullptr;

    auto fixture = std::make_unique<CraCefFixture>();
    fixture->listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (fixture->listener == INVALID_SOCKET) return nullptr;
    sockaddr_in address{};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fixture->listener, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0 ||
        listen(fixture->listener, 8) != 0) return nullptr;
    int length = sizeof(address);
    if (getsockname(fixture->listener, reinterpret_cast<sockaddr *>(&address), &length) != 0) return nullptr;
    fixture->port = ntohs(address.sin_port);
    *port = fixture->port;
    fixture->worker = std::thread([server = fixture.get()] { server->serve(); });
    return fixture.release();
}

void craCefFixtureStop(CraCefFixture *fixture) { delete fixture; }

int32_t craCefFixtureCount(CraCefFixture *fixture, int32_t route) {
    return fixture && route >= 0 && route < static_cast<int32_t>(fixture->requests.size()) ? fixture->requests[route].load() : -1;
}
