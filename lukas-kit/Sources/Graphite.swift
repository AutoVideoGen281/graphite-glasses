import Foundation

// Pure Swift, no BLE permissions required. Use one fresh assembler per armed transfer.
enum A2 {
    static let service = "4fee8700-0622-4841-8d74-58a84ad9ed12"
    static let button = "4fee8701-0622-4841-8d74-58a84ad9ed12"
    static let audio = "4fee8702-0622-4841-8d74-58a84ad9ed12"
    static let jpeg = "4fee8703-0622-4841-8d74-58a84ad9ed12"
    static let reply = "4fee8704-0622-4841-8d74-58a84ad9ed12"
    static let steps = [7,8,9,10,11,12,13,14,16,17,19,21,23,25,28,31,34,37,41,45,50,55,60,66,73,80,88,97,107,118,130,143,157,173,190,209,230,253,279,307,337,371,408,449,494,544,598,658,724,796,876,963,1060,1166,1282,1411,1552,1707,1878,2066,2272,2499,2749,3024,3327,3660,4026,4428,4871,5358,5894,6484,7132,7845,8630,9493,10442,11487,12635,13899,15289,16818,18500,20350,22385,24623,27086,29794,32767]
    static let offset = [-1,-1,-1,-1,2,4,6,8]
    static func u16(_ b:[UInt8],_ k:Int) -> Int { Int(b[k]) | (Int(b[k+1]) << 8) }
    static func u32(_ b:[UInt8],_ k:Int) -> UInt32 { UInt32(u16(b,k)) | (UInt32(u16(b,k+2)) << 16) }
    static func press(_ data:Data) -> UInt32? {
        let b=Array(data)
        guard b.count==6, b[0]==1, b[1]==1 else {return nil}
        return u32(b,2)
    }
    static func crc(_ b:[UInt8]) -> UInt32 {
        var c=UInt32.max
        for a in b {
            c ^= UInt32(a)
            for _ in 0..<8 { c=(c>>1) ^ (c&1==1 ? 0xedb88320 : 0) }
        }
        return ~c
    }
    struct Audio {
        private(set) var id:Int?
        private(set) var pcm=[Int16](repeating:0,count:16000)
        private(set) var seen=Set<Int>()
        var complete:Bool {seen.count==100}
        mutating func append(_ data:Data) -> Bool {
            let b=Array(data)
            guard b.count==88,b[0]==1,b[1]==2,b[4]<100,b[7]<89,b[87]&0xf0==0 else{return false}
            let k=Int(b[4]), session=u16(b,2)
            guard id==nil || id==session,!seen.contains(k) else{return false}
            id=session
            var i=Int(b[7]),p=Int(Int16(bitPattern:UInt16(u16(b,5))))
            pcm[k*160]=Int16(p)
            for n in 1..<160 {
                let v=Int(b[8+(n-1)/2])
                let code=n%2==1 ? v&15 : v>>4
                let step=steps[i]
                var d=step>>3
                if code&4 != 0 {d+=step}
                if code&2 != 0 {d+=step>>1}
                if code&1 != 0 {d+=step>>2}
                p=max(-32768,min(32767,p+(code<8 ? d : -d)))
                i=max(0,min(88,i+offset[code&7]))
                pcm[160*k+n]=Int16(p)
            }
            seen.insert(k)
            return true
        }
    }
    struct Picture {
        private(set) var id:Int?
        private var bytes=[UInt8]()
        private var check:UInt32=0
        private(set) var seen=Set<Int>()
        private(set) var image:Data?
        private(set) var failed=false
        mutating func append(_ data:Data) -> Bool {
            let b=Array(data)
            guard b.count>=13,b[0]==1,b[1]==3 else{return false}
            let k=Int(b[4]), total=Int(b[5]), n=u16(b,6), checksum=u32(b,8), session=u16(b,2)
            guard (4...8192).contains(n),total==(n+75)/76,k<total,b.count==12+min(76,n-76*k) else{return false}
            if id==nil {id=session;check=checksum;bytes=[UInt8](repeating:0,count:n)}
            guard id==session,check==checksum,n==bytes.count,!seen.contains(k) else{return false}
            bytes.replaceSubrange(k*76..<(k*76+b.count-12),with:b.dropFirst(12))
            seen.insert(k)
            if seen.count==total {
                if crc(bytes)==check, bytes.starts(with:[255,216]),bytes.suffix(2).elementsEqual([255,217]) {image=Data(bytes)}
                else {failed=true}
            }
            return true
        }
    }
}
