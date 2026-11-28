package steamworks;

import java.io.PrintStream;

/** Replaces SteamAPI of Anuken's steamworks4j (used by Mindustry) on arm64, where Valve ships no libsteam_api.so.
 * The original loads x86-64 libraries, fails, and Mindustry then shows a Steam error at every start and writes a
 * steam-error-log file into its folder. With this class the game sees a Steam client that is not running and goes on
 * without Steam features. The methods are the original's. */
public class SteamAPI{
    public static void loadLibraries(){
    }

    public static void skipLoadLibraries(){
    }

    public static boolean restartAppIfNecessary(int appId){
        return false;
    }

    public static boolean init(){
        return false;
    }

    public static void shutdown(){
    }

    public static boolean isSteamRunning(){
        return false;
    }

    public static boolean isSteamRunning(boolean checkNative){
        return false;
    }

    public static void printDebugInfo(PrintStream stream){
        stream.println("  Steam API initialized: false");
        stream.println("  Steam client active: false");
    }

    static boolean isIsNativeAPILoaded(){
        return false;
    }

    public static void releaseCurrentThreadMemory(){
    }

    public static void runCallbacks(){
    }

    static long getSteamAppsPointer(){ return 0; }
    static long getSteamControllerPointer(){ return 0; }
    static long getSteamFriendsPointer(){ return 0; }
    static long getSteamHTTPPointer(){ return 0; }
    static long getSteamMatchmakingPointer(){ return 0; }
    static long getSteamMatchmakingServersPointer(){ return 0; }
    static long getSteamNetworkingPointer(){ return 0; }
    static long getSteamRemoteStoragePointer(){ return 0; }
    static long getSteamScreenshotsPointer(){ return 0; }
    static long getSteamUGCPointer(){ return 0; }
    static long getSteamUserPointer(){ return 0; }
    static long getSteamUserStatsPointer(){ return 0; }
    static long getSteamUtilsPointer(){ return 0; }
}
