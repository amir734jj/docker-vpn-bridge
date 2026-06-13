Put your .ovpn file here.

The container grabs the first .ovpn or .conf it finds.

If your VPN needs a login, make a credentials.txt:
  line 1: username
  line 2: password

and add this to your .ovpn:
  auth-user-pass /etc/openvpn/credentials.txt
