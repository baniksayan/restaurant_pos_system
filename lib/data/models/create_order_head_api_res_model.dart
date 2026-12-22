class CreateOrderHeadApiResModel {
  OrderHeadResponseData? data;
  String? message;
  bool? isSuccess;
  int? statusCode;

  CreateOrderHeadApiResModel({
    this.data,
    this.message,
    this.isSuccess,
    this.statusCode,
  });

  CreateOrderHeadApiResModel.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    data =
        rawData is Map<String, dynamic>
            ? OrderHeadResponseData.fromJson(rawData)
            : (rawData is Map
                ? OrderHeadResponseData.fromJson(
                    Map<String, dynamic>.from(rawData),
                  )
                : null);
    message = json['message']?.toString();
    isSuccess = json['isSuccess'] is bool ? json['isSuccess'] as bool : null;
    statusCode = (json['statusCode'] as num?)?.toInt();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    if (this.data != null) {
      data['data'] = this.data!.toJson();
    }
    data['message'] = message;
    data['isSuccess'] = isSuccess;
    data['statusCode'] = statusCode;
    return data;
  }
}

class OrderHeadResponseData {
  String? orderId;
  String? generatedOrderNo;
  int? orderNo;
  String? response;

  OrderHeadResponseData({
    this.orderId,
    this.generatedOrderNo,
    this.orderNo,
    this.response,
  });

  OrderHeadResponseData.fromJson(Map<String, dynamic> json) {
    orderId = json['orderId'];
    generatedOrderNo = json['generatedOrderNo'];
    orderNo = json['orderNo'];
    response = json['response'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['orderId'] = orderId;
    data['generatedOrderNo'] = generatedOrderNo;
    data['orderNo'] = orderNo;
    data['response'] = response;
    return data;
  }
}
