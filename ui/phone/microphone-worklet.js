// Accumulate ~20 ms at a time. Nothing is ever played to the speaker.
class PhoneInput extends AudioWorkletProcessor {
  constructor(){
    super()
    this.samples=new Float32Array(1024)
    this.used=0
  }
  process(inputs){
    const samples=inputs[0]?.[0]
    if(samples)for(const sample of samples){
      this.samples[this.used++]=sample
      if(this.used===this.samples.length){
        this.port.postMessage(this.samples,[this.samples.buffer])
        this.samples=new Float32Array(1024)
        this.used=0
      }
    }
    return true
  }
}
registerProcessor('nuphy-phone-input',PhoneInput)
