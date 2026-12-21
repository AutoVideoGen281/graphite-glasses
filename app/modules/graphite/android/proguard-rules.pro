# TDLib finds this class and its methods by name.
-keep class org.drinkless.tdlib.** { *; }

# Called from C++ by name.
-keep class com.graphiteglasses.phone.Whisper { native <methods>; }
# sherpa-onnx's library reads these classes' fields by name.
-keep class com.k2fsa.sherpa.onnx.** { *; }
