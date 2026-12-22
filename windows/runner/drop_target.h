#ifndef RUNNER_DROP_TARGET_H_
#define RUNNER_DROP_TARGET_H_

#include <ole2.h>
#include <windows.h>

#include <functional>
#include <string>
#include <vector>

// Receives files and folders dragged from Explorer.
class DropTarget : public IDropTarget {
 public:
  // |on_hover| tells whether files are above the window.
  DropTarget(std::function<void(bool)> on_hover,
             std::function<void(std::vector<std::wstring>)> on_drop);
  virtual ~DropTarget() = default;

  // IUnknown:
  IFACEMETHODIMP QueryInterface(REFIID id, void** object) override;
  IFACEMETHODIMP_(ULONG) AddRef() override;
  IFACEMETHODIMP_(ULONG) Release() override;

  // IDropTarget:
  IFACEMETHODIMP DragEnter(IDataObject* data, DWORD keys, POINTL point,
                           DWORD* effect) override;
  IFACEMETHODIMP DragOver(DWORD keys, POINTL point, DWORD* effect) override;
  IFACEMETHODIMP DragLeave() override;
  IFACEMETHODIMP Drop(IDataObject* data, DWORD keys, POINTL point,
                      DWORD* effect) override;

 private:
  LONG references_ = 1;
  bool accepts_ = false;
  std::function<void(bool)> on_hover_;
  std::function<void(std::vector<std::wstring>)> on_drop_;
};

#endif  // RUNNER_DROP_TARGET_H_
