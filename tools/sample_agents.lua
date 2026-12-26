-- Invented agents for the pictures and for the sample on the editor page.
return {
    waiting = { count = 1, items = {
        { id = "a_1", title = "Sửa lỗi đăng nhập trên trang quản trị", where = "webshop · PC", icon = "claude", age = "4 phút" },
    } },
    working = { count = 2, items = {
        { id = "a_2", title = "Viết test cho API đơn hàng", where = "webshop · PC", icon = "openai", age = "12 phút" },
        { id = "a_3", title = "Dịch tài liệu sang tiếng Anh", where = "docs · Mac", icon = "robot", age = "1 giờ" },
    } },
    done = { count = 5, items = {
        { id = "a_4", title = "Thiết kế lại trang báo cáo", where = "baocao · Mac", icon = "claude", age = "vừa xong" },
        { id = "a_5", title = "Rà soát bảo mật", where = "webshop · PC", icon = "openai", age = "35 phút" },
        { id = "a_6", title = "Cập nhật thư viện", where = "blog · PC", icon = "robot", age = "2 giờ" },
    } },
}
