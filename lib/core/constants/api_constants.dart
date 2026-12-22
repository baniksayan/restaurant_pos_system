class ApiConstants {
  ApiConstants._();

  // Base URL
  static String baseUrl = "https://PosproAPI.gobiens.com/Stage/api/";

  // Auth endpoints
  static const String lookupRestaurants = "Auth/LookupRestaurants";
  static const String login = "Auth/Login";
  static const String refreshToken = "Auth/RefreshToken";
  static const String myRestaurants = "Auth/MyRestaurants";
  static const String logout = "Auth/Logout";

  // Setup & table endpoints
  static const String getCompanyInfo = 'Setting/GetCompanyInfo';
  static const String getOrderChannelTypes = 'Setting/GetOrderChannelTypes';
  static const String getTablesByOutlet = 'Setting/OrderChannelListByType';
  static const String updateTableChannelStatus = 'Setting/UpdateTableChannelStatus';
  static const String getRunningTable = 'Order/getRunningTable';
  static const String getRunningTableSearch = 'Order/GetRunningTableSearch';
  static const String getOrderChannel = 'Order/getOrderChanel';
  static const String getWaiterList = 'Order/getWaiterList';

  // Menu endpoints
  static const String getMenuSections = 'Order/getMenuSectionWithPagination';
  static const String getPosMenu = 'Product/GetPosMenu';
  static const String getPosItemOptions = 'Product/GetPosItemOptions';

  // Customer & order taking endpoints
  static const String getCustomerByMobileNo = 'Order/getCustomerByMobileNo';
  static const String getCustomerByName = 'Order/getCustomerByName';
  static const String createOrderHead = 'Order/saveOrderHead';
  static const String saveOrderLines = 'Order/SaveOrderLines';
  static const String createKotWithOrderLines = 'Order/CreateKotWithOrderLines';

  // Viewing and changing an order
  static const String getOrderDetailById = 'Order/getOrderDetailById';
  static const String orderView = 'Order/orderview';
  static const String getOrderHeadList = 'Order/getOrderHeadList';
  static const String updateOrderQty = 'Order/UpdateOrderQty';
  static const String deleteOrderItem = 'Order/DeleteOrderItem';
  static const String updateItemNote = 'Order/UpdateItemNote';
  static const String updateOrderStatus = 'Order/updateOrderStatus';
  static const String updateOrderOrderChannel = 'Order/UpdateOrderOrderChannel';
  static const String updateOrderHeadStatus = 'Order/UpdateOrderHeadStatus';

  // Kitchen / KOT endpoints
  static const String fetchKotDetails = 'Order/fetchKotDetails';
  static const String updateKotHeadStatus = 'Order/UpdateKotHeadStatus';
  static const String updateKotDetails = 'Order/updateKotDetails';
  static const String getAllKot = 'Order/GetAllKOT';
  static const String getKotById = 'Order/GetKOTById';

  // Billing, payment & day-end endpoints
  static const String getOrderDetailForBill = 'Order/GetOrderDetalForBill';
  static const String getTaxDt = 'Order/getTaxDt';
  static const String getPaymentModes = 'Order/GetPaymentMode';
  static const String createBill = 'Order/createBill';
  static const String savePayment = 'Order/SavePayment';
  static const String getPaymentDetailsByBillId = 'Order/GetPaymentDtByBillId';
  static const String getBillDetailByBillId = 'Order/getBillDetailByBillId';
  static const String getBillHdDtById = 'Order/GetBillHdDtById';
  static const String getBillForReprint = 'Order/GetBillForReprint';
  static const String getBillHeadList = 'Order/getBillHeadList';
  static const String getOrdersForBilling = 'Order/getOrdersForBilling';
  static const String getOrdersForBillingByCustName =
      'Order/getOrdersForBillingByCustName';
  static const String getOrderReportByDate = 'Order/GetOrderReportByDate';
  static const String getDaySummary = 'Order/GetDaySummary';
  static const String closeDay = 'Order/CloseDay';
}

class ApiMethods {
  static const String get = 'GET';
  static const String post = 'POST';
  static const String put = 'PUT';
  static const String delete = 'DELETE';
  static const String patch = 'PATCH';
}
