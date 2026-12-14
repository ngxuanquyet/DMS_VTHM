/// Quyền xem tab «Sản phẩm» (#26951): danh sách `permissions` của người dùng (lưu lúc đăng nhập) chứa route gác
/// `GET /dms/products`, hoặc `*` (super admin).
const String productCatalogPermission = '/dms/product-catalog/index';

bool canViewProductCatalog(List<String>? permissions, {bool isSuperAdmin = false}) {
  if (isSuperAdmin) return true;
  if (permissions == null) return false;
  return permissions.contains('*') || permissions.contains(productCatalogPermission);
}
