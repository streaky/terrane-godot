//! Nonblocking TCP operations unavailable to synchronous Terrane callbacks.
//! The source layer owns frame policy, queue bounds, and link simulation.

use socket2::{Domain, Protocol, Socket, Type};
use std::io::{ErrorKind, Read};
use std::net::SocketAddr;
use std::sync::LazyLock;
use std::time::Instant;

// Linux socket ABI values used by this narrowly scoped boundary.
const EINPROGRESS: i32 = 115;
const MSG_NOSIGNAL: i32 = 0x4000;

pub fn listen(address: &str) -> Option<Socket> {
    let address: SocketAddr = address.parse().ok()?;
    let socket = tcp_socket(address)?;
    socket.set_reuse_address(true).ok()?;
    socket.bind(&address.into()).ok()?;
    socket.listen(32).ok()?;
    Some(socket)
}

pub fn address(socket: &Socket) -> String {
    socket
        .local_addr()
        .ok()
        .and_then(|address| address.as_socket())
        .map_or_else(String::new, |address| address.to_string())
}

pub fn accept(listener: &Socket) -> Option<Socket> {
    let (socket, _) = listener.accept().ok()?;
    socket.set_nonblocking(true).ok()?;
    socket.set_tcp_nodelay(true).ok()?;
    Some(socket)
}

pub fn connect(address: &str) -> Option<Socket> {
    let address: SocketAddr = address.parse().ok()?;
    let socket = tcp_socket(address)?;
    socket.set_tcp_nodelay(true).ok()?;
    if let Err(error) = socket.connect(&address.into()) {
        // Linux EINPROGRESS: the kernel is conducting the nonblocking handshake.
        if error.raw_os_error() != Some(EINPROGRESS) {
            return None;
        }
    }
    Some(socket)
}

fn tcp_socket(address: SocketAddr) -> Option<Socket> {
    let socket = Socket::new(Domain::for_address(address), Type::STREAM, Some(Protocol::TCP)).ok()?;
    socket.set_nonblocking(true).ok()?;
    Some(socket)
}

pub fn status(socket: &Socket) -> i128 {
    if !matches!(socket.take_error(), Ok(None)) {
        return -1;
    }
    match socket.peer_addr() {
        Ok(_) => 1,
        Err(error) if error.kind() == ErrorKind::NotConnected => 0,
        Err(_) => -1,
    }
}

pub fn read(mut socket: &Socket, buffer: &mut Vec<u8>, limit: usize) -> i128 {
    let mut storage = [0_u8; 4096];
    match socket.read(&mut storage[..limit]) {
        Ok(0) => -1,
        Ok(count) => {
            buffer.extend_from_slice(&storage[..count]);
            count as i128
        }
        Err(error) if matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::Interrupted) => 0,
        Err(_) => -1,
    }
}

pub fn write(socket: &Socket, data: &[u8], offset: usize) -> i128 {
    // Linux MSG_NOSIGNAL: a disconnected peer returns an error, not SIGPIPE.
    match socket.send_with_flags(&data[offset..], MSG_NOSIGNAL) {
        Ok(0) => -1,
        Ok(count) => count as i128,
        Err(error) if matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::Interrupted) => 0,
        Err(_) => -1,
    }
}

pub fn encode_frame(message: &str) -> Option<Vec<u8>> {
    if message.len() > 4096 {
        return None;
    }
    let mut frame = Vec::with_capacity(2 + message.len());
    frame.extend_from_slice(&(message.len() as u16).to_be_bytes());
    frame.extend_from_slice(message.as_bytes());
    Some(frame)
}

pub fn monotonic_ms() -> i128 {
    static START: LazyLock<Instant> = LazyLock::new(Instant::now);
    START.elapsed().as_millis() as i128
}
