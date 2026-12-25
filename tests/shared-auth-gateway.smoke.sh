#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

gateway=$(sed 's@https://damail.microstacks.local {@:28880 {@; /tls internal/d; s/127\.0\.0\.1:80/127.0.0.1:28881/g' shared-auth.Caddyfile)
fixture='
:28881 {
	route {
		handle /api/stack/check {
			route {
				@ready header_regexp Cookie owner=valid
				respond @ready 204
				redir * /login 303
			}
		}
		header /api/stack/logout X-Fixture-Logout revoked
		redir /api/stack/logout / 303
		respond /api/stack/bridge SESSION_BRIDGE
		respond / DAMAIL
	}
}
:18191 {
	respond /login SHARED_AUTH
}
:18190 {
	redir /google /api/oauth/google/start?via=stack 303
	respond /google/token PRIVATE_ONLY
}
'
cid=$(docker create --entrypoint /bin/sh -e "CONFIG=$gateway
$fixture" caddy:2 -ec '
	printf "%s\n" "$CONFIG" > /tmp/Caddyfile
	caddy run --config /tmp/Caddyfile --adapter caddyfile >/tmp/caddy.log 2>&1 &
	pid=$!
	trap "kill $pid 2>/dev/null || true" EXIT
	for i in 1 2 3 4 5; do
		if nc -z -w 1 127.0.0.1 28880; then break; fi
		sleep 1
	done
	check() {
		response=$({
			printf "%s %s HTTP/1.1\r\nHost: damail.microstacks.local\r\nCookie: %s\r\nConnection: close\r\n\r\n" "$1" "$2" "$3"
			sleep 0.2
		} | nc -w 4 127.0.0.1 28880 | tr -d "\r")
		printf "%s %s: " "$1" "$2"
		printf "%s\n" "$response" | grep -m 1 -Fx "$4" ||
			{ printf "%s\n" "$response"; cat /tmp/caddy.log; exit 1; }
	}
	check GET / "" "Location: /login"
	check GET /login "" SHARED_AUTH
	check GET /api/stack/bridge "" SESSION_BRIDGE
	check GET / owner=valid DAMAIL
	check POST /logout owner=valid "Location: /"
	check POST /logout owner=valid "X-Fixture-Logout: revoked"
	check GET /logout "" "Location: /"
	check GET /google "" "Location: /login"
	check GET /google owner=valid "Location: /api/oauth/google/start?via=stack"
	check POST /google/token owner=valid "HTTP/1.1 404 Not Found"
	check GET /api/stack/check owner=valid "HTTP/1.1 404 Not Found"
')
trap 'docker rm -f "$cid" >/dev/null' EXIT
docker start "$cid" >/dev/null
status=$(docker wait "$cid")
docker logs "$cid"
test "$status" = 0
