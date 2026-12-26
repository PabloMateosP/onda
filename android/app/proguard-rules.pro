# NewPipeExtractor / Rhino references desktop JDK classes unavailable on Android
-dontwarn java.beans.**
-dontwarn javax.script.**
-dontwarn jdk.dynalink.**
-dontwarn org.mozilla.javascript.**

# Keep Rhino & NewPipeExtractor classes intact for JS signature evaluation
-keep class org.mozilla.javascript.** { *; }
-keep class org.schabi.newpipe.extractor.** { *; }
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
