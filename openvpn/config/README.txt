# =============================================
# Place your .ovpn file in this directory
# =============================================
#
# The OpenVPN container will automatically find
# and use the first .ovpn or .conf file it finds here.
#
# If your VPN provider requires credentials,
# create a file called "credentials.txt" with:
#   Line 1: username
#   Line 2: password
#
# Then add this to your .ovpn file:
#   auth-user-pass /etc/openvpn/credentials.txt
