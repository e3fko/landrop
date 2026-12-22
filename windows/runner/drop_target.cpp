#include "drop_target.h"

#include <shellapi.h>

#include <utility>

namespace {

FORMATETC FileListFormat() {
  return {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
}

}  // namespace

DropTarget::DropTarget(std::function<void(bool)> on_hover,
                       std::function<void(std::vector<std::wstring>)> on_drop)
    : on_hover_(std::move(on_hover)), on_drop_(std::move(on_drop)) {}

IFACEMETHODIMP DropTarget::QueryInterface(REFIID id, void** object) {
  if (id == IID_IUnknown || id == IID_IDropTarget) {
    *object = static_cast<IDropTarget*>(this);
    AddRef();
    return S_OK;
  }
  *object = nullptr;
  return E_NOINTERFACE;
}

IFACEMETHODIMP_(ULONG) DropTarget::AddRef() {
  return ::InterlockedIncrement(&references_);
}

IFACEMETHODIMP_(ULONG) DropTarget::Release() {
  const LONG count = ::InterlockedDecrement(&references_);
  if (count == 0) {
    delete this;
  }
  return count;
}

IFACEMETHODIMP DropTarget::DragEnter(IDataObject* data, DWORD keys,
                                     POINTL point, DWORD* effect) {
  FORMATETC format = FileListFormat();
  accepts_ = data->QueryGetData(&format) == S_OK;
  if (accepts_) {
    on_hover_(true);
  }
  return DragOver(keys, point, effect);
}

IFACEMETHODIMP DropTarget::DragOver(DWORD keys, POINTL point, DWORD* effect) {
  *effect = accepts_ ? (*effect & DROPEFFECT_COPY) : DROPEFFECT_NONE;
  return S_OK;
}

IFACEMETHODIMP DropTarget::DragLeave() {
  if (accepts_) {
    on_hover_(false);
  }
  accepts_ = false;
  return S_OK;
}

IFACEMETHODIMP DropTarget::Drop(IDataObject* data, DWORD keys, POINTL point,
                                DWORD* effect) {
  std::vector<std::wstring> paths;
  FORMATETC format = FileListFormat();
  STGMEDIUM medium = {};
  if (accepts_ && SUCCEEDED(data->GetData(&format, &medium))) {
    HDROP drop = static_cast<HDROP>(medium.hGlobal);
    const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    for (UINT i = 0; i < count; ++i) {
      const UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
      std::wstring path(length + 1, L'\0');
      ::DragQueryFileW(drop, i, path.data(), length + 1);
      path.resize(length);
      paths.push_back(std::move(path));
    }
    ::ReleaseStgMedium(&medium);
  }
  *effect = paths.empty() ? DROPEFFECT_NONE : (*effect & DROPEFFECT_COPY);
  DragLeave();
  if (!paths.empty()) {
    on_drop_(std::move(paths));
  }
  return S_OK;
}
