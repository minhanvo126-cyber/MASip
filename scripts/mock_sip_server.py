#!/usr/bin/env python3
"""Minimal standard-library UDP SIP server for local MASip testing.

Supports REGISTER, OPTIONS, INVITE (with 100/180/200 + SDP & RTP echo or --reject-code),
ACK, CANCEL (+ 487 Request Terminated), BYE, and interactive incoming-call simulation.
"""

import argparse
import re
import socket
import sys
import threading
import time
import uuid
from typing import Dict, List, Optional, Tuple


SIP_REASON_PHRASES: Dict[int, str] = {
    100: "Trying",
    180: "Ringing",
    200: "OK",
    202: "Accepted",
    400: "Bad Request",
    401: "Unauthorized",
    403: "Forbidden",
    404: "Not Found",
    408: "Request Timeout",
    480: "Temporarily Unavailable",
    481: "Call/Transaction Does Not Exist",
    486: "Busy Here",
    487: "Request Terminated",
    500: "Server Internal Error",
    503: "Service Unavailable",
    603: "Decline",
}


class RTPEchoWorker:
    """Lightweight UDP RTP echo socket so PJSIP sees bidirectional media packets."""

    def __init__(self, bind_host: str, port: int) -> None:
        self.bind_host = bind_host
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            self.sock.bind((bind_host, port))
        except OSError:
            self.sock.bind((bind_host, 0))
        self.port = int(self.sock.getsockname()[1])
        self.sock.settimeout(0.5)
        self._stop_event = threading.Event()
        self._thread = threading.Thread(target=self._run, name="rtp-echo", daemon=True)
        self._thread.start()

    def _run(self) -> None:
        while not self._stop_event.is_set():
            try:
                data, addr = self.sock.recvfrom(2048)
                if data:
                    self.sock.sendto(data, addr)
            except socket.timeout:
                continue
            except OSError:
                break

    def stop(self) -> None:
        self._stop_event.set()
        try:
            self.sock.close()
        except OSError:
            pass


def parse_sip_message(raw_bytes: bytes) -> Optional[dict]:
    try:
        text = raw_bytes.decode("utf-8", errors="replace")
    except Exception:
        return None

    if "\r\n\r\n" in text:
        head, body = text.split("\r\n\r\n", 1)
        sep = "\r\n"
    elif "\n\n" in text:
        head, body = text.split("\n\n", 1)
        sep = "\n"
    else:
        head, body = text, ""
        sep = "\r\n"

    lines = [line for line in head.split(sep) if line.strip() != ""]
    if not lines:
        return None

    start_line = lines[0].strip()
    headers: Dict[str, List[str]] = {}
    for line in lines[1:]:
        if ":" not in line:
            continue
        name, value = line.split(":", 1)
        key = name.strip().lower()
        headers.setdefault(key, []).append(value.strip())

    is_response = start_line.upper().startswith("SIP/2.0 ")
    method = ""
    request_uri = ""
    status_code = 0

    if is_response:
        parts = start_line.split(" ", 2)
        if len(parts) >= 2 and parts[1].isdigit():
            status_code = int(parts[1])
    else:
        parts = start_line.split(" ", 2)
        if len(parts) < 2:
            return None
        method = parts[0].upper()
        request_uri = parts[1]

    return {
        "is_response": is_response,
        "start_line": start_line,
        "method": method,
        "request_uri": request_uri,
        "status_code": status_code,
        "headers": headers,
        "body": body,
    }


def first_header(msg: dict, name: str, default: str = "") -> str:
    values = msg["headers"].get(name.lower(), [])
    return values[0] if values else default


def all_headers(msg: dict, name: str) -> List[str]:
    return list(msg["headers"].get(name.lower(), []))


def extract_uri(header_value: str) -> str:
    match = re.search(r"<([^>]+)>", header_value)
    if match:
        return match.group(1).strip()
    return header_value.split(";", 1)[0].strip()


def extract_user_from_uri(uri_or_hdr: str) -> str:
    uri = extract_uri(uri_or_hdr)
    match = re.match(r"sips?:([^@>;]+)@", uri, re.IGNORECASE)
    if match:
        return match.group(1)
    return uri


def ensure_to_tag(to_hdr: str, tag: str) -> str:
    if ";tag=" in to_hdr.lower():
        return to_hdr
    return f"{to_hdr};tag={tag}"


def rewrite_via_for_response(via_values: List[str], src_addr: Tuple[str, int]) -> List[str]:
    if not via_values:
        return []
    src_ip, src_port = src_addr
    updated = list(via_values)
    top = updated[0]
    if ";received=" not in top.lower():
        top = f"{top};received={src_ip}"
    if re.search(r";rport(?=$|;)", top, re.IGNORECASE):
        top = re.sub(r";rport(?=$|;)", f";rport={src_port}", top, count=1, flags=re.IGNORECASE)
    updated[0] = top
    return updated


class MockSIPServer:
    def __init__(
        self,
        host: str,
        port: int,
        ring_delay: float,
        reject_code: Optional[int],
        rtp_port: int,
        once: bool,
        auto_exit: Optional[float],
    ) -> None:
        self.host = host
        self.port = port
        self.ring_delay = max(0.0, ring_delay)
        self.reject_code = reject_code
        self.rtp_port = rtp_port
        self.once = once
        self.auto_exit = auto_exit

        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.sock.bind((self.host, self.port))
        self.port = int(self.sock.getsockname()[1])
        self.sock.settimeout(0.5)

        self.lock = threading.RLock()
        self.stop_event = threading.Event()
        self.registrations: Dict[str, dict] = {}
        self.last_registered_key: Optional[str] = None
        self.calls: Dict[str, dict] = {}
        self.rtp_echo: Optional[RTPEchoWorker] = None

    def _log(self, message: str) -> None:
        ts = time.strftime("%H:%M:%S")
        print(f"[{ts}] {message}", flush=True)

    def _send(self, payload: str, addr: Tuple[str, int]) -> None:
        try:
            self.sock.sendto(payload.encode("utf-8"), addr)
        except OSError as exc:
            self._log(f"Send error to {addr}: {exc}")

    def _build_sdp(self, rtp_port: int) -> str:
        sdp_ip = "127.0.0.1" if self.host in ("0.0.0.0", "") else self.host
        sess_id = str(int(time.time()))
        lines = [
            "v=0",
            f"o=masip-mock {sess_id} {sess_id} IN IP4 {sdp_ip}",
            "s=MASip Mock Call",
            f"c=IN IP4 {sdp_ip}",
            "t=0 0",
            f"m=audio {rtp_port} RTP/AVP 8 0 101",
            "a=rtpmap:8 PCMA/8000",
            "a=rtpmap:0 PCMU/8000",
            "a=rtpmap:101 telephone-event/8000",
            "a=fmtp:101 0-16",
            "a=sendrecv",
        ]
        return "\r\n".join(lines) + "\r\n"

    def _build_response(
        self,
        req: dict,
        src_addr: Tuple[str, int],
        status_code: int,
        to_tag: Optional[str] = None,
        extra_headers: Optional[List[str]] = None,
        body: str = "",
        cseq_override: Optional[str] = None,
    ) -> str:
        reason = SIP_REASON_PHRASES.get(status_code, "Status")
        vias = rewrite_via_for_response(all_headers(req, "via"), src_addr)
        from_hdr = first_header(req, "from")
        to_hdr = first_header(req, "to")
        if to_tag:
            to_hdr = ensure_to_tag(to_hdr, to_tag)
        call_id = first_header(req, "call-id")
        cseq = cseq_override or first_header(req, "cseq")

        body_bytes = body.encode("utf-8")
        lines = [f"SIP/2.0 {status_code} {reason}"]
        for via in vias:
            lines.append(f"Via: {via}")
        lines.append(f"From: {from_hdr}")
        lines.append(f"To: {to_hdr}")
        lines.append(f"Call-ID: {call_id}")
        lines.append(f"CSeq: {cseq}")
        lines.append("User-Agent: MASip-Mock-SIP/1.0")
        if extra_headers:
            lines.extend(extra_headers)
        lines.append(f"Content-Length: {len(body_bytes)}")
        return "\r\n".join(lines) + "\r\n\r\n" + body

    def _ensure_rtp_echo(self) -> int:
        with self.lock:
            if self.rtp_echo is None:
                bind_ip = "127.0.0.1" if self.host in ("0.0.0.0", "") else self.host
                self.rtp_echo = RTPEchoWorker(bind_ip, self.rtp_port)
            return self.rtp_echo.port

    def _handle_register(self, msg: dict, addr: Tuple[str, int]) -> None:
        from_hdr = first_header(msg, "from")
        contact_hdr = first_header(msg, "contact")
        expires_hdr = first_header(msg, "expires", "180")
        user = extract_user_from_uri(from_hdr) or "unknown"

        expires_val = 180
        m_exp = re.search(r"expires=(\d+)", contact_hdr, re.IGNORECASE)
        if m_exp:
            expires_val = int(m_exp.group(1))
        elif expires_hdr.isdigit():
            expires_val = int(expires_hdr)

        contact_uri = extract_uri(contact_hdr) if contact_hdr else f"sip:{user}@{addr[0]}:{addr[1]}"

        with self.lock:
            if expires_val == 0:
                self.registrations.pop(user, None)
                if self.last_registered_key == user:
                    self.last_registered_key = next(iter(self.registrations), None)
            else:
                self.registrations[user] = {
                    "user": user,
                    "addr": addr,
                    "contact": contact_uri,
                    "from": from_hdr,
                    "updated_at": time.time(),
                }
                self.last_registered_key = user

        tag = uuid.uuid4().hex[:8]
        resp_contact = f"<{contact_uri}>;expires={expires_val}"
        resp = self._build_response(
            msg,
            addr,
            200,
            to_tag=tag,
            extra_headers=[f"Contact: {resp_contact}", f"Expires: {expires_val}"],
        )
        self._send(resp, addr)
        self._log(f"REGISTER {user} from {addr[0]}:{addr[1]} -> 200 OK (expires={expires_val}s)")

    def _handle_options(self, msg: dict, addr: Tuple[str, int]) -> None:
        tag = uuid.uuid4().hex[:8]
        resp = self._build_response(
            msg,
            addr,
            200,
            to_tag=tag,
            extra_headers=["Allow: INVITE, ACK, CANCEL, BYE, OPTIONS, REGISTER, REFER"],
        )
        self._send(resp, addr)

    def _handle_invite(self, msg: dict, addr: Tuple[str, int]) -> None:
        call_id = first_header(msg, "call-id")
        from_hdr = first_header(msg, "from")
        to_hdr = first_header(msg, "to")
        cseq = first_header(msg, "cseq")
        target_user = extract_user_from_uri(msg["request_uri"]) or "target"

        with self.lock:
            existing = self.calls.get(call_id)
            if existing is not None:
                # Ignore duplicate INVITE retransmission while ringing or active
                return
            to_tag = uuid.uuid4().hex[:8]
            cancel_event = threading.Event()
            self.calls[call_id] = {
                "call_id": call_id,
                "addr": addr,
                "from": from_hdr,
                "to": ensure_to_tag(to_hdr, to_tag),
                "to_tag": to_tag,
                "invite_msg": msg,
                "invite_cseq": cseq,
                "request_uri": msg["request_uri"],
                "state": "ringing",
                "cancel_event": cancel_event,
                "direction": "inbound_to_server",
            }

        self._log(f"INVITE -> {target_user} (Call-ID: {call_id}) from {addr[0]}:{addr[1]}")
        self._send(self._build_response(msg, addr, 100), addr)

        if self.reject_code is not None:
            reject_resp = self._build_response(msg, addr, self.reject_code, to_tag=to_tag)
            self._send(reject_resp, addr)
            self._log(f"INVITE rejected with {self.reject_code} {SIP_REASON_PHRASES.get(self.reject_code, '')}")
            with self.lock:
                self.calls.pop(call_id, None)
            if self.once:
                self.stop_event.set()
            return

        self._send(self._build_response(msg, addr, 180, to_tag=to_tag), addr)

        def answer_later() -> None:
            if cancel_event.wait(self.ring_delay):
                return
            with self.lock:
                call = self.calls.get(call_id)
                if not call or call["state"] != "ringing":
                    return
                call["state"] = "answered"
                rtp_port = self._ensure_rtp_echo()
            sdp = self._build_sdp(rtp_port)
            contact_host = "127.0.0.1" if self.host in ("0.0.0.0", "") else self.host
            ok_resp = self._build_response(
                msg,
                addr,
                200,
                to_tag=to_tag,
                extra_headers=[
                    f"Contact: <sip:{target_user}@{contact_host}:{self.port}>",
                    "Content-Type: application/sdp",
                ],
                body=sdp,
            )
            self._send(ok_resp, addr)
            self._log(f"200 OK sent for Call-ID {call_id} (RTP echo port {rtp_port})")

        threading.Thread(target=answer_later, name=f"invite-{call_id[:8]}", daemon=True).start()

    def _handle_ack(self, msg: dict, addr: Tuple[str, int]) -> None:
        call_id = first_header(msg, "call-id")
        with self.lock:
            call = self.calls.get(call_id)
            if call and call["state"] == "answered":
                call["state"] = "confirmed"
        self._log(f"ACK received for Call-ID {call_id}")

    def _handle_cancel(self, msg: dict, addr: Tuple[str, int]) -> None:
        call_id = first_header(msg, "call-id")
        self._send(self._build_response(msg, addr, 200), addr)

        with self.lock:
            call = self.calls.pop(call_id, None)
        if call is not None:
            call["cancel_event"].set()
            inv_msg = call["invite_msg"]
            resp_487 = self._build_response(
                inv_msg,
                call["addr"],
                487,
                to_tag=call["to_tag"],
                cseq_override=call["invite_cseq"],
            )
            self._send(resp_487, call["addr"])
            self._log(f"CANCEL processed -> 200 OK + 487 Request Terminated (Call-ID: {call_id})")
        if self.once:
            self.stop_event.set()

    def _handle_bye(self, msg: dict, addr: Tuple[str, int]) -> None:
        call_id = first_header(msg, "call-id")
        self._send(self._build_response(msg, addr, 200), addr)
        with self.lock:
            self.calls.pop(call_id, None)
        self._log(f"BYE processed -> 200 OK (Call-ID: {call_id})")
        if self.once:
            self.stop_event.set()

    def _handle_refer(self, msg: dict, addr: Tuple[str, int]) -> None:
        refer_to = first_header(msg, "refer-to")
        self._send(self._build_response(msg, addr, 202, to_tag=uuid.uuid4().hex[:8]), addr)
        self._log(f"REFER ({refer_to}) -> 202 Accepted")

    def _handle_sip_response(self, msg: dict, addr: Tuple[str, int]) -> None:
        call_id = first_header(msg, "call-id")
        cseq = first_header(msg, "cseq")
        status_code = msg["status_code"]
        self._log(f"Response {status_code} ({cseq}) for Call-ID {call_id}")

        if 200 <= status_code < 300 and "INVITE" in cseq.upper():
            with self.lock:
                call = self.calls.get(call_id)
                if not call:
                    return
                call["state"] = "confirmed"
                remote_to = first_header(msg, "to") or call["to"]
                call["to"] = remote_to
                target_uri = extract_uri(first_header(msg, "contact")) or call["request_uri"]
                from_hdr = call["from"]
                cseq_num = cseq.split()[0] if cseq else "1"

            local_ip = "127.0.0.1" if self.host in ("0.0.0.0", "") else self.host
            branch = f"z9hG4bK-{uuid.uuid4().hex[:10]}"
            ack_lines = [
                f"ACK {target_uri} SIP/2.0",
                f"Via: SIP/2.0/UDP {local_ip}:{self.port};branch={branch};rport",
                f"From: {from_hdr}",
                f"To: {remote_to}",
                f"Call-ID: {call_id}",
                f"CSeq: {cseq_num} ACK",
                "Max-Forwards: 70",
                "Content-Length: 0",
            ]
            self._send("\r\n".join(ack_lines) + "\r\n\r\n", addr)
            self._log(f"Sent ACK for outgoing Call-ID {call_id}")
        elif status_code >= 300 and "INVITE" in cseq.upper():
            with self.lock:
                self.calls.pop(call_id, None)

    def initiate_incoming_call(self, caller_ext: str, caller_name: Optional[str] = None) -> None:
        local_ip = "127.0.0.1" if self.host in ("0.0.0.0", "") else self.host
        call_id = f"mock-{uuid.uuid4().hex[:12]}@{local_ip}"
        from_tag = uuid.uuid4().hex[:8]
        branch = f"z9hG4bK-{uuid.uuid4().hex[:10]}"
        display = f'"{caller_name}" ' if caller_name else ""
        from_hdr = f"{display}<sip:{caller_ext}@{local_ip}:{self.port}>;tag={from_tag}"

        with self.lock:
            if not self.last_registered_key or self.last_registered_key not in self.registrations:
                self._log("No registered MASip client found. Register MASip first before running 'call'.")
                return
            reg = self.registrations[self.last_registered_key]
            target_addr = reg["addr"]
            target_uri = reg["contact"]
            to_uri = extract_uri(reg["from"]) or target_uri
            to_hdr = f"<{to_uri}>"
            rtp_port = self._ensure_rtp_echo()
            self.calls[call_id] = {
                "call_id": call_id,
                "addr": target_addr,
                "from": from_hdr,
                "to": to_hdr,
                "request_uri": target_uri,
                "state": "calling",
                "direction": "outbound_from_server",
                "cseq": 1,
            }

        sdp = self._build_sdp(rtp_port)

        body_bytes = sdp.encode("utf-8")
        lines = [
            f"INVITE {target_uri} SIP/2.0",
            f"Via: SIP/2.0/UDP {local_ip}:{self.port};branch={branch};rport",
            "Max-Forwards: 70",
            f"From: {from_hdr}",
            f"To: {to_hdr}",
            f"Call-ID: {call_id}",
            "CSeq: 1 INVITE",
            f"Contact: <sip:{caller_ext}@{local_ip}:{self.port}>",
            "Content-Type: application/sdp",
            f"Content-Length: {len(body_bytes)}",
        ]
        self._send("\r\n".join(lines) + "\r\n\r\n" + sdp, target_addr)
        self._log(f"Sent simulated incoming INVITE from {caller_ext} to {target_uri} (Call-ID: {call_id})")

    def hangup_active_calls(self) -> None:
        with self.lock:
            active_items = list(self.calls.items())

        if not active_items:
            self._log("No active calls to hang up.")
            return

        local_ip = "127.0.0.1" if self.host in ("0.0.0.0", "") else self.host
        for call_id, call in active_items:
            addr = call["addr"]
            branch = f"z9hG4bK-{uuid.uuid4().hex[:10]}"
            if call.get("direction") == "outbound_from_server":
                from_hdr = call["from"]
                to_hdr = call["to"]
                req_uri = call["request_uri"]
                cseq = int(call.get("cseq", 1)) + 1
            else:
                from_hdr = call["to"]
                to_hdr = call["from"]
                req_uri = extract_uri(to_hdr)
                cseq = 2

            lines = [
                f"BYE {req_uri} SIP/2.0",
                f"Via: SIP/2.0/UDP {local_ip}:{self.port};branch={branch};rport",
                "Max-Forwards: 70",
                f"From: {from_hdr}",
                f"To: {to_hdr}",
                f"Call-ID: {call_id}",
                f"CSeq: {cseq} BYE",
                "Content-Length: 0",
            ]
            self._send("\r\n".join(lines) + "\r\n\r\n", addr)
            with self.lock:
                self.calls.pop(call_id, None)
            self._log(f"Sent BYE for Call-ID {call_id}")

    def print_status(self) -> None:
        with self.lock:
            regs = dict(self.registrations)
            calls = dict(self.calls)
        self._log(f"Registered clients ({len(regs)}): {', '.join(regs.keys()) or 'none'}")
        self._log(f"Active calls ({len(calls)}): {', '.join(calls.keys()) or 'none'}")

    def _dispatch(self, data: bytes, addr: Tuple[str, int]) -> None:
        msg = parse_sip_message(data)
        if not msg:
            return
        if msg["is_response"]:
            self._handle_sip_response(msg, addr)
            return

        method = msg["method"]
        if method == "REGISTER":
            self._handle_register(msg, addr)
        elif method == "OPTIONS":
            self._handle_options(msg, addr)
        elif method == "INVITE":
            self._handle_invite(msg, addr)
        elif method == "ACK":
            self._handle_ack(msg, addr)
        elif method == "CANCEL":
            self._handle_cancel(msg, addr)
        elif method == "BYE":
            self._handle_bye(msg, addr)
        elif method == "REFER":
            self._handle_refer(msg, addr)
        else:
            self._send(self._build_response(msg, addr, 200), addr)

    def _cli_loop(self) -> None:
        if sys.stdin is None or sys.stdin.closed:
            return
        while not self.stop_event.is_set():
            try:
                line = sys.stdin.readline()
            except (OSError, ValueError):
                break
            if line == "":
                # EOF (non-interactive or closed stdin): stop CLI loop quietly
                break
            cmd = line.strip()
            if not cmd:
                continue
            parts = cmd.split(maxsplit=2)
            action = parts[0].lower()
            if action == "call" and len(parts) >= 2:
                caller_name = parts[2] if len(parts) >= 3 else None
                self.initiate_incoming_call(parts[1], caller_name)
            elif action == "bye":
                self.hangup_active_calls()
            elif action in ("status", "list"):
                self.print_status()
            elif action in ("quit", "exit"):
                self.stop_event.set()
                break
            else:
                self._log("Commands: call <ext> [name] | bye | status | quit")

    def serve(self) -> None:
        self._log(f"MASip Mock SIP Server listening on UDP {self.host}:{self.port}")
        if self.reject_code is not None:
            self._log(f"INVITE reject mode active: returning SIP {self.reject_code}")
        self._log("Interactive commands: 'call <ext> [name]' (simulate incoming call), 'bye', 'status', 'quit'")

        if self.auto_exit is not None and self.auto_exit > 0:
            timer = threading.Timer(self.auto_exit, self.stop_event.set)
            timer.daemon = True
            timer.start()

        cli_thread = threading.Thread(target=self._cli_loop, name="mock-sip-cli", daemon=True)
        cli_thread.start()

        try:
            while not self.stop_event.is_set():
                try:
                    data, addr = self.sock.recvfrom(65535)
                except socket.timeout:
                    continue
                except OSError:
                    break
                if data:
                    self._dispatch(data, addr)
        except KeyboardInterrupt:
            self._log("Shutting down...")
        finally:
            self.stop_event.set()
            with self.lock:
                if self.rtp_echo is not None:
                    self.rtp_echo.stop()
                    self.rtp_echo = None
            try:
                self.sock.close()
            except OSError:
                pass


def main() -> int:
    parser = argparse.ArgumentParser(description="Local UDP Mock SIP Server for MASip")
    parser.add_argument("--host", default="127.0.0.1", help="Bind IP address (default: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=5060, help="Bind UDP port (default: 5060)")
    parser.add_argument("--ring-delay", type=float, default=0.4, help="Seconds between 180 Ringing and 200 OK (default: 0.4)")
    parser.add_argument("--reject-code", type=int, default=None, help="Reject INVITE with SIP status code (e.g. 486, 403)")
    parser.add_argument("--rtp-port", type=int, default=40000, help="UDP port for SDP & RTP echo (default: 40000)")
    parser.add_argument("--once", action="store_true", help="Exit automatically after one completed call/cancel/reject")
    parser.add_argument("--auto-exit", type=float, default=None, help="Auto exit after N seconds")
    args = parser.parse_args()

    server = MockSIPServer(
        host=args.host,
        port=args.port,
        ring_delay=args.ring_delay,
        reject_code=args.reject_code,
        rtp_port=args.rtp_port,
        once=args.once,
        auto_exit=args.auto_exit,
    )
    server.serve()
    return 0


if __name__ == "__main__":
    sys.exit(main())
