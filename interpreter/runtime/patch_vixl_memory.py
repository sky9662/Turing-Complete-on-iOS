"""Add an optional, thread-local data-access hook to exact VIXL 5.1 headers.

Default execution and native stack guards are unchanged. The hook handles only
an explicitly owned logical data partition; no guest byte becomes host code.
"""
import argparse,hashlib,json,pathlib
def patch(root):
    header=root/'src/aarch64/simulator-aarch64.h'
    source=root/'src/aarch64/simulator-aarch64.cc'
    originals={p:p.read_text(encoding='utf-8') for p in [header,source]}
    if 'SetExternalDataHook' in originals[header]:raise ValueError('Source already patched')
    expected={header:'4867be931376446ec664ccb5518b5fe09dfb0712ce8d945d8f87419114b3e371',source:'6db912c05ac327751c9e14bc2203df02987089e886176071d1ef44e503714bfc'}
    for path,text in originals.items():
        if hashlib.sha256(text.encode()).hexdigest()!=expected[path]:raise ValueError('Unexpected pinned VIXL source hash')
    def replace(s,old,new):
        if s.count(old)!=1:raise ValueError('Unexpected VIXL 5.1 source anchor')
        return s.replace(old,new)
    h=replace(originals[header],'class Memory {\n public:\n','''class Memory {
 public:
  // Hook result: zero = native fallback, positive = handled, negative = fault.
  // Access modes: 0 = read, 1 = write, 2 = non-faulting read probe.
  struct ExternalDataHook {
    int (*callback)(void*, uint64_t, void*, size_t, unsigned);
    void* context;
  };
  static ExternalDataHook SetExternalDataHook(ExternalDataHook next) {
    ExternalDataHook previous = external_data_hook_;
    external_data_hook_ = next;
    return previous;
  }
  int ExternalDataAccess(uint64_t address, void* data, size_t size,
                         unsigned mode) const {
    if (!external_data_hook_.callback) return 0;
    return external_data_hook_.callback(external_data_hook_.context,
                                        address, data, size, mode);
  }
''')
    h=replace(h,'    memcpy(&value, base, sizeof(value));','''    int external = ExternalDataAccess(reinterpret_cast<uintptr_t>(base),
                                      &value, sizeof(value), 0);
    if (external < 0) throw "guest_data_read_fault";
    if (external > 0) return value;
    memcpy(&value, base, sizeof(value));''')
    h=replace(h,'    memcpy(base, &value, sizeof(value));','''    int external = ExternalDataAccess(reinterpret_cast<uintptr_t>(base),
                                      &value, sizeof(value), 1);
    if (external < 0) throw "guest_data_write_fault";
    if (external > 0) return;
    memcpy(base, &value, sizeof(value));''')
    h=replace(h,'  SimStack::Allocated stack_;','''  inline static thread_local ExternalDataHook external_data_hook_{nullptr, nullptr};
  SimStack::Allocated stack_;''')
    c=replace(originals[source],'bool Simulator::CanReadMemory(uintptr_t address, size_t size) {','''bool Simulator::CanReadMemory(uintptr_t address, size_t size) {
  int external = memory_.ExternalDataAccess(memory_.AddressUntag(address),
                                             nullptr, size, 2);
  if (external != 0) return external > 0;''')
    for path,text in [(header,h),(source,c)]:
        with path.open('w',encoding='utf-8',newline='\n') as file:file.write(text)
    return {str(p.relative_to(root)):{'before':hashlib.sha256(originals[p].encode()).hexdigest(),'after':hashlib.sha256(p.read_bytes()).hexdigest()} for p in [header,source]}
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('root',type=pathlib.Path);a=p.parse_args();print(json.dumps(patch(a.root),indent=2))
