package android.net;

import java.net.NetworkInterface;
import java.net.SocketException;

/** Exposes the desktop network state for legacy callers, without probing the Internet. */
public class ConnectivityManager {

    public static final int TYPE_MOBILE = 0;
    public static final int TYPE_WIFI = 1;
    public static final int TYPE_ETHERNET = 9;

    public Network[] getAllNetworks() {
        return new Network[0];
    }

    public Network getActiveNetwork() {
        return null;
    }

    public NetworkCapabilities getNetworkCapabilities(Network network) {
        return null;
    }

    public LinkProperties getLinkProperties(Network network) {
        return null;
    }

    public NetworkInfo getActiveNetworkInfo() {
        try {
            var interfaces = NetworkInterface.getNetworkInterfaces();
            while (interfaces != null && interfaces.hasMoreElements()) {
                var network = interfaces.nextElement();
                if (network.isUp() && !network.isLoopback() && network.inetAddresses().anyMatch(address ->
                        !address.isAnyLocalAddress() && !address.isLoopbackAddress() && !address.isLinkLocalAddress())) {
                    return new NetworkInfo();
                }
            }
        } catch (SocketException | SecurityException unavailable) {
            return null;
        }
        return null;
    }
}
