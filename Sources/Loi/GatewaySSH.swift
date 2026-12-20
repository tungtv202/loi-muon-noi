import Foundation

/// SSH destinations are explicit configuration; no shell or network-route selection.
enum GatewaySSH {
    private static func host(_ config:Configuration) throws -> String {
        let host=config.effectiveSSHHost
        let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-@:")
        guard config.manageTunnel,!host.isEmpty,!host.hasPrefix("-"),host.count<=255,
              host.unicodeScalars.allSatisfy({allowed.contains($0)}) else {
            throw APIError.message("Nhập SSH host hợp lệ, ví dụ user@speech-server.")
        }
        return host
    }
    static func tunnelArguments(_ config:Configuration) throws -> [String] {
        let destination=try host(config)
        guard let url=URLComponents(string:config.gatewayURL),url.scheme == "http",
              ["127.0.0.1","localhost"].contains(url.host ?? ""),
              url.user == nil,url.password == nil,url.query == nil,url.fragment == nil,
              url.path == "/v1",
              let port=url.port,(1024...65535).contains(port) else {
            throw APIError.message("Khi dùng SSH tunnel, gateway cần địa chỉ http://127.0.0.1:PORT/v1 với cổng từ 1024.")
        }
        return ["-N","-o","BatchMode=yes","-o","ExitOnForwardFailure=yes","-o","ServerAliveInterval=15",
                "-o","ServerAliveCountMax=2","-o","ConnectTimeout=10","-L","127.0.0.1:\(port):127.0.0.1:18910","--",destination]
    }
    static func tokenArguments(_ config:Configuration) throws -> [String] {
        ["-o","BatchMode=yes","-o","ConnectTimeout=10","--",try host(config),"cat ~/.config/loi-community/gateway-token"]
    }
}
