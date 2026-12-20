import Carbon

/// Resolve the key interpreted as V with Command, including Dvorak/non-Latin layouts.
enum PasteKeycode {
    static func findV(translate:(UInt16)->String?)->UInt16 {
        (UInt16(0)..<128).first { translate($0)?.lowercased() == "v" } ?? 9
    }
    @MainActor static func current()->UInt16 {
        guard let source=TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property=TISGetInputSourceProperty(source,kTISPropertyUnicodeKeyLayoutData) else { return 9 }
        let data=Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes=CFDataGetBytePtr(data) else { return 9 }
        let layout=UnsafeRawPointer(bytes).assumingMemoryBound(to:UCKeyboardLayout.self)
        return findV { key in
            var dead:UInt32=0,length=0,chars=[UniChar](repeating:0,count:4)
            let status=UCKeyTranslate(layout,key,UInt16(kUCKeyActionDisplay),UInt32(cmdKey >> 8),
                                     UInt32(LMGetKbdType()),OptionBits(1 << kUCKeyTranslateNoDeadKeysBit),
                                     &dead,4,&length,&chars)
            guard status == noErr,length>0,length<=4 else { return nil }
            return String(utf16CodeUnits:chars,count:Int(length))
        }
    }
}
