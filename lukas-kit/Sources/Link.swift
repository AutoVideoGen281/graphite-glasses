import Foundation
enum G4 {
 static let service="4fee8400-0622-4841-8d74-58a84ad9ed12"
 static let notify="4fee8401-0622-4841-8d74-58a84ad9ed12"
 static let write="4fee8402-0622-4841-8d74-58a84ad9ed12"
 static func packet(_ type:Int,_ id:UInt32,_ k:Int=0,_ n:Int=0,_ payload:[UInt8]=[]) -> Data {
    precondition(payload.count<=83)
    var b=[UInt8](repeating:0,count:97)
    func put(_ v:UInt32,_ offset:Int,_ length:Int){
      for i in 0..<length { b[offset+i]=UInt8(truncatingIfNeeded:v>>(8*i)) }
    }
    b[0]=4;b[1]=UInt8(type);put(id,2,4);put(UInt32(k),6,2);put(UInt32(n),8,2)
    b.replaceSubrange(10..<(10+payload.count),with:payload)
    put(A2.crc(Array(b.prefix(93))),93,4)
    return Data(b)
 }
 struct Frame {
    let id:UInt32,kind:Int,k:Int,n:Int,body:[UInt8]
    var missing:[Int] {
      guard (kind==15 || kind==19),n>0,n<=1200,k<n else{return []}
      if body[0]&1==0 {return [k]}
      return (0..<min(n-k,664)).compactMap { i in
        (body[i/8] & (UInt8(1) << (i%8))) != 0 ? k+i : nil
      }
    }
    init?(_ d:Data){
      let b=Array(d)
      guard b.count==97,b[0]==4,A2.crc(Array(b.prefix(93)))==A2.u32(b,93) else{return nil}
      id=A2.u32(b,2);kind=Int(b[1]);k=A2.u16(b,6);n=A2.u16(b,8);body=Array(b[10..<93])
    }
 }
 static func encode(_ samples:[Int16],id:UInt32)->[Data]{
    guard !samples.isEmpty,samples.count<=192000 else{return []}
    let count=(samples.count+159)/160
    return (0..<count).map { k in
      func sample(_ j:Int)->Int { let i=160*k+j;return i<samples.count ? Int(samples[i]):0 }
      var p=sample(0),idx=0,b=[UInt8](repeating:0,count:83)
      while idx<88 && A2.steps[idx]<abs(sample(1)-p){idx+=1}
      b[0]=UInt8(truncatingIfNeeded:p);b[1]=UInt8(truncatingIfNeeded:p>>8);b[2]=UInt8(idx)
      for j in 1..<160 {
        let delta=sample(j)-p
        var c=delta<0 ? 8:0,r=abs(delta),s=A2.steps[idx],q=s>>3
        for m in [4,2,1] {if r>=s {r-=s;c |= m;q+=s};s >>= 1}
        p=max(-32768,min(32767,p+(c<8 ? q : -q)))
        idx=max(0,min(88,idx+A2.offset[c&7]))
        b[3+(j-1)/2] |= UInt8(c<<((j%2==1) ? 0:4))
      }
      return packet(3,id,k,count,b)
    }
 }
 struct Input {
   let id:UInt32
   var voice=[Int:[UInt8]](),photo=[Int:[UInt8]]()
   var jpeg=Data(),pcm=[Int16](),accepted=false
   mutating func ingest(_ f:Frame)->Data? {
     guard f.id==id else{return nil}
     if f.kind==1 && f.k<800 && f.n==0 && f.body[2]<89 && f.body[82]<16 {voice[f.k]=f.body}
     if f.kind==2 && f.n<=8192 && f.k*83<f.n {photo[f.k]=f.body}
     guard f.kind==10,f.k>0,f.k<=800,f.n<=8192 else{return nil}
     if !accepted {
       for i in 0..<f.k where voice[i]==nil {return packet(11,id,i)}
       for i in 0..<((f.n+82)/83) where photo[i]==nil {return packet(12,id,i)}
       var a=A2.Audio()
       for i in 0..<f.k {
         if i%100==0 {a=A2.Audio()}
         let k=i%100
         let header:[UInt8]=[1,2,1,0,UInt8(k)]
         guard a.append(Data(header+voice[i]!)) else {return nil}
         pcm.append(contentsOf:a.pcm[(160*k)..<(160*k+160)])
       }
       for i in 0..<((f.n+82)/83){jpeg.append(contentsOf:photo[i]!.prefix(min(83,f.n-i*83)))}
       if f.n>0 && (!jpeg.starts(with:[255,216]) || !jpeg.suffix(2).elementsEqual([255,217])) {return packet(18,id)}
       accepted=true
     }
     return packet(13,id,f.k,f.n)
   }
 }
}
