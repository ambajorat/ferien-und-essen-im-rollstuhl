# kotlinx.serialization
-keepclassmembers class de.bajorat.barrierefreiunterwegs.** { *** Companion; }
-keepclasseswithmembers class de.bajorat.barrierefreiunterwegs.** { kotlinx.serialization.KSerializer serializer(...); }
-keep,includedescriptorclasses class de.bajorat.barrierefreiunterwegs.**$$serializer { *; }
# osmdroid
-dontwarn org.osmdroid.**
